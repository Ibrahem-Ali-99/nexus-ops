'use strict';

const crypto = require('crypto');
const fs = require('fs/promises');
const os = require('os');
const path = require('path');
const { execFile } = require('child_process');
const { promisify } = require('util');

const execFileAsync = promisify(execFile);

class nexusOpsDocumentGuard {
  description = {
    displayName: 'NEXUS OPS Document Guard',
    name: 'nexusOpsDocumentGuard',
    group: ['transform'],
    version: 1,
    description: 'Validates a PDF binary and computes a SHA-256 hash without exposing document contents',
    defaults: { name: 'NEXUS OPS Document Guard' },
    inputs: ['main'],
    outputs: ['main'],
    properties: [
      { displayName: 'Binary Property', name: 'binaryProperty', type: 'string', default: 'data' },
      { displayName: 'Maximum Size (bytes)', name: 'maxBytes', type: 'number', default: 10485760, typeOptions: { minValue: 1 } },
      { displayName: 'Maximum Pages', name: 'maxPages', type: 'number', default: 20, typeOptions: { minValue: 1, maxValue: 100 } },
    ],
  };

  async execute() {
    const output = [];
    const binaryProperty = String(this.getNodeParameter('binaryProperty', 0) || 'data');
    const maxBytes = Number(this.getNodeParameter('maxBytes', 0) || 10485760);
    const maxPages = Math.max(1, Math.min(100, Number(this.getNodeParameter('maxPages', 0) || 20)));
    const items = this.getInputData();
    for (let index = 0; index < items.length; index += 1) {
      const input = items[index] || { json: {} };
      const binary = input.binary?.[binaryProperty];
      const metadata = {
        source: input.json?.source || 'unknown',
        source_document_id: input.json?.source_document_id || input.json?.message_id || null,
        file_name: binary?.fileName || '',
        mime_type: binary?.mimeType || '',
      };
      let buffer;
      let errorCode = null;
      try {
        buffer = await this.helpers.getBinaryDataBuffer(index, binaryProperty);
      } catch {
        errorCode = 'BINARY_DATA_UNAVAILABLE';
      }
      const sizeBytes = buffer ? buffer.length : 0;
      const hash = buffer ? crypto.createHash('sha256').update(buffer).digest('hex') : null;
      const head = buffer ? buffer.subarray(0, 5).toString('ascii') : '';
      const tail = buffer ? buffer.subarray(Math.max(0, buffer.length - 2048)).toString('latin1') : '';
      const isPdf = metadata.mime_type === 'application/pdf' || /\.pdf$/i.test(metadata.file_name);
      let pageCount = null;
      if (buffer && sizeBytes <= maxBytes && isPdf && head === '%PDF-' && tail.includes('%%EOF')) {
        let tempRoot;
        try {
          tempRoot = await fs.mkdtemp(path.join(os.tmpdir(), 'nexus-ops-guard-'));
          const pdfPath = path.join(tempRoot, 'document.pdf');
          const env = { PATH: '/usr/local/bin:/usr/bin:/bin', LANG: 'C', HOME: tempRoot, TMPDIR: tempRoot };
          await fs.writeFile(pdfPath, buffer, { mode: 0o600 });
          try {
            const info = await execFileAsync('pdfinfo', [pdfPath], { env, timeout: 30000, maxBuffer: 128 * 1024 });
            const pageLine = String(info.stdout || '').split(/\r?\n/).find((line) => /^Pages:\s*\d+/i.test(line));
            pageCount = pageLine ? Number(pageLine.replace(/^Pages:\s*/i, '').trim()) : null;
          } catch {
            const renderRoot = path.join(tempRoot, 'pages');
            await fs.mkdir(renderRoot, { recursive: true });
            const imagePrefix = path.join(renderRoot, 'page');
            await execFileAsync('pdftoppm', ['-png', '-scale-to', '160', '-f', '1', '-l', String(maxPages + 1), pdfPath, imagePrefix], { env, timeout: 30000, maxBuffer: 128 * 1024 });
            const images = (await fs.readdir(renderRoot)).filter((name) => /^page-\d+\.png$/.test(name));
            pageCount = images.length;
          }
        } catch {
          pageCount = null;
        } finally {
          if (tempRoot) await fs.rm(tempRoot, { recursive: true, force: true }).catch(() => {});
        }
      }
      const integrity = Boolean(buffer && sizeBytes <= maxBytes && isPdf && head === '%PDF-' && tail.includes('%%EOF') && pageCount !== null && pageCount > 0 && pageCount <= maxPages);
      if (!buffer) errorCode = errorCode || 'BINARY_DATA_UNAVAILABLE';
      else if (sizeBytes > maxBytes) errorCode = 'DOCUMENT_TOO_LARGE';
      else if (!isPdf) errorCode = 'UNSUPPORTED_FILE_TYPE';
      else if (head !== '%PDF-') errorCode = 'PDF_HEADER_INVALID';
      else if (!tail.includes('%%EOF')) errorCode = 'PDF_EOF_MARKER_MISSING';
      else if (pageCount === null) errorCode = 'PDF_PAGE_COUNT_UNAVAILABLE';
      else if (pageCount > maxPages) errorCode = 'DOCUMENT_TOO_MANY_PAGES';
      output.push({
        json: {
          ...input.json,
          document_guard: {
            ...metadata,
            size_bytes: sizeBytes,
            sha256: hash,
            integrity_status: integrity ? 'valid' : 'invalid',
            error_code: errorCode,
            max_bytes: maxBytes,
            page_count: pageCount,
            max_pages: maxPages,
          },
        },
        ...(input.binary ? { binary: input.binary } : {}),
      });
    }
    return [output];
  }
}

module.exports = { nexusOpsDocumentGuard };

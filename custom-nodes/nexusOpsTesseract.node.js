'use strict';

const fs = require('fs/promises');
const os = require('os');
const path = require('path');
const { execFile } = require('child_process');
const { performance } = require('perf_hooks');
const { promisify } = require('util');

const execFileAsync = promisify(execFile);
const MAX_DOCUMENT_BYTES = 10 * 1024 * 1024;
const DOCUMENT_BUDGET_MS = 120_000;

class nexusOpsTesseract {
  description = {
    displayName: 'NEXUS OPS Tesseract OCR',
    name: 'nexusOpsTesseract',
    group: ['transform'],
    version: 1,
    description: 'Local OCR fallback for scanned PDFs using Tesseract and Poppler',
    defaults: { name: 'NEXUS OPS Tesseract OCR' },
    inputs: ['main'],
    outputs: ['main'],
    properties: [
      { displayName: 'Binary Property', name: 'binaryProperty', type: 'string', default: 'data' },
      { displayName: 'Language', name: 'language', type: 'string', default: 'eng' },
      { displayName: 'DPI', name: 'dpi', type: 'number', default: 220, typeOptions: { minValue: 72, maxValue: 600 } },
      { displayName: 'Maximum Pages', name: 'maxPages', type: 'number', default: 20, typeOptions: { minValue: 1, maxValue: 100 } },
    ],
  };

  async execute() {
    const output = [];
    const binaryProperty = String(this.getNodeParameter('binaryProperty', 0) || 'data');
    const language = String(this.getNodeParameter('language', 0) || 'eng').replace(/[^A-Za-z0-9_+-]/g, '');
    const dpi = Math.max(72, Math.min(600, Number(this.getNodeParameter('dpi', 0) || 220)));
    const maxPages = Math.max(1, Math.min(100, Number(this.getNodeParameter('maxPages', 0) || 20)));
    const items = this.getInputData();
    for (let index = 0; index < items.length; index += 1) {
      const input = items[index] || { json: {} };
      let tempRoot;
      let ocrText = '';
      let status = 'failed';
      let errorCode = null;
      let pageCount = 0;
      try {
        const buffer = await this.helpers.getBinaryDataBuffer(index, binaryProperty);
        if (buffer.length > MAX_DOCUMENT_BYTES) throw new Error('OCR_DOCUMENT_TOO_LARGE');
        if (buffer.subarray(0, 5).toString('ascii') !== '%PDF-') throw new Error('OCR_INVALID_PDF');
        tempRoot = await fs.mkdtemp(path.join(os.tmpdir(), 'nexus-ops-ocr-'));
        const pdfPath = path.join(tempRoot, 'document.pdf');
        const imagePrefix = path.join(tempRoot, 'page');
        const env = { PATH: '/usr/local/bin:/usr/bin:/bin', LANG: 'C', HOME: tempRoot, TMPDIR: tempRoot };
        const deadline = performance.now() + DOCUMENT_BUDGET_MS;
        const remaining = () => {
          const time = Math.floor(deadline - performance.now());
          if (time <= 0) throw new Error('OCR_TIME_BUDGET_EXCEEDED');
          return time;
        };
        await fs.writeFile(pdfPath, buffer, { mode: 0o600 });
        const edge = String(Math.min(3200, Math.ceil(dpi * 12)));
        await execFileAsync('pdftoppm', ['-png', '-scale-to', edge, '-f', '1', '-l', String(maxPages), pdfPath, imagePrefix], { env, timeout: remaining(), maxBuffer: 1024 * 1024 });
        const images = (await fs.readdir(tempRoot)).filter((name) => /^page-\d+\.png$/.test(name)).sort();
        pageCount = images.length;
        if (!images.length) throw new Error('OCR_RENDER_NO_PAGES');
        const pages = [];
        for (const image of images) {
          const result = await execFileAsync('tesseract', [path.join(tempRoot, image), 'stdout', '-l', language, '--psm', '6'], { env, timeout: remaining(), maxBuffer: 2 * 1024 * 1024 });
          pages.push(String(result.stdout || '').trim());
        }
        ocrText = pages.filter(Boolean).join('\n\n');
        status = ocrText ? 'succeeded' : 'empty';
        if (!ocrText) errorCode = 'OCR_EMPTY_TEXT';
      } catch (error) {
        const message = String(error?.message || 'OCR_FAILED');
        errorCode = error?.code === 'ENOENT' ? 'OCR_TOOL_UNAVAILABLE'
          : error?.killed ? 'OCR_TIME_BUDGET_EXCEEDED'
            : (/^OCR_[A-Z_]+$/.test(message) ? message : 'OCR_FAILED');
      } finally {
        if (tempRoot) await fs.rm(tempRoot, { recursive: true, force: true }).catch(() => {});
      }
      output.push({ json: { ...input.json, ocr: { method: 'tesseract', status, text: ocrText, page_count: pageCount, error_code: errorCode, language, dpi } }, ...(input.binary ? { binary: input.binary } : {}) });
    }
    return [output];
  }
}

module.exports = { nexusOpsTesseract };

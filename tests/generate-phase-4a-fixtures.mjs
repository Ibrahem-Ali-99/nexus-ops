import { mkdir, readFile, unlink, writeFile } from 'node:fs/promises';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { deflateSync } from 'node:zlib';
import path from 'node:path';

const execFileAsync = promisify(execFile);
const root = path.resolve('tests/fixtures/phase-4a');

function pdfText(lines) {
  const escaped = lines.map((line) => String(line).replaceAll('\\', '\\\\').replaceAll('(', '\\(').replaceAll(')', '\\)'));
  return ['BT', '/F1 18 Tf', '72 760 Td', ...escaped.flatMap((line, index) => [index ? '0 -28 Td' : '', `(${line}) Tj`]), 'ET'].filter(Boolean).join('\n');
}

function makePdf(objects) {
  const chunks = [Buffer.from('%PDF-1.4\n%\xE2\xE3\xCF\xD3\n')];
  const offsets = [0];
  for (let i = 0; i < objects.length; i += 1) {
    offsets.push(Buffer.concat(chunks).length);
    const object = objects[i];
    chunks.push(Buffer.from(`${i + 1} 0 obj\n`));
    chunks.push(Buffer.isBuffer(object) ? object : Buffer.from(object));
    chunks.push(Buffer.from('\nendobj\n'));
  }
  const xrefOffset = Buffer.concat(chunks).length;
  let xref = `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n`;
  for (let i = 1; i < offsets.length; i += 1) xref += `${String(offsets[i]).padStart(10, '0')} 00000 n \n`;
  xref += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xrefOffset}\n%%EOF\n`;
  chunks.push(Buffer.from(xref));
  return Buffer.concat(chunks);
}

function digitalInvoice({ missing = false, badTotal = false, invoiceNumber = 'INV-4A-0001', badTotalValue = '351.00' } = {}) {
  const lines = [
    'INVOICE',
    `Invoice number: ${invoiceNumber}`,
    'Supplier: ACME Industrial Supplies Ltd',
    ...(missing ? [] : ['Supplier tax identifier: TAX-ACME-001']),
    'Invoice date: 2026-11-20',
    ...(missing ? [] : ['Due date: 2026-12-20']),
    'Currency: USD',
    'Purchase order: PO-4A-1001',
    'Line item: Hosting appliance',
    'Quantity: 2',
    'Unit price: 125.50',
    'Line total: 251.00',
    'Line item: SSD storage',
    'Quantity: 1',
    'Unit price: 49.00',
    'Line total: 49.00',
    'Subtotal: 300.00',
    'Tax: 54.00',
    'Discounts: 4.00',
    `Total amount: ${badTotal ? badTotalValue : '350.00'}`,
  ];
  const content = pdfText(lines);
  return makePdf([
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    `<< /Length ${Buffer.byteLength(content)} >>\nstream\n${content}\nendstream`,
  ]);
}

function scannedPdfFromPpm(ppm) {
  let cursor = 0;
  const readToken = () => {
    while (cursor < ppm.length && /\s/.test(String.fromCharCode(ppm[cursor]))) cursor += 1;
    const start = cursor;
    while (cursor < ppm.length && !/\s/.test(String.fromCharCode(ppm[cursor]))) cursor += 1;
    return ppm.subarray(start, cursor).toString('ascii');
  };
  const magic = readToken();
  if (magic !== 'P6') throw new Error('Expected P6 PPM');
  const width = Number(readToken());
  const height = Number(readToken());
  const max = Number(readToken());
  if (!width || !height || max !== 255) throw new Error('Unsupported PPM');
  while (cursor < ppm.length && /\s/.test(String.fromCharCode(ppm[cursor]))) cursor += 1;
  const compressed = deflateSync(ppm.subarray(cursor));
  const content = `q\n${width} 0 0 ${height} 0 0 cm\n/Im1 Do\nQ`;
  return makePdf([
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /XObject << /Im1 4 0 R >> >> /Contents 5 0 R >>',
    Buffer.concat([Buffer.from(`<< /Type /XObject /Subtype /Image /Width ${width} /Height ${height} /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode /Length ${compressed.length} >>\nstream\n`), compressed, Buffer.from('\nendstream')]),
    `<< /Length ${Buffer.byteLength(content)} >>\nstream\n${content}\nendstream`,
  ]);
}

await mkdir(root, { recursive: true });
const digital = digitalInvoice();
const missing = digitalInvoice({ missing: true });
const badTotal = digitalInvoice({ badTotal: true });
const nativeDigital = digitalInvoice({ invoiceNumber: 'INV-4A-NATIVE' });
const nativeBadTotal = digitalInvoice({ badTotal: true, badTotalValue: '999.00', invoiceNumber: 'INV-4A-BAD' });
await writeFile(path.join(root, 'digital-invoice.pdf'), digital);
await writeFile(path.join(root, 'native-digital-invoice.pdf'), nativeDigital);
await writeFile(path.join(root, 'native-incorrect-total.pdf'), nativeBadTotal);
await writeFile(path.join(root, 'missing-fields.pdf'), missing);
await writeFile(path.join(root, 'incorrect-total.pdf'), badTotal);
await writeFile(path.join(root, 'duplicate-invoice.pdf'), digital);
await writeFile(path.join(root, 'malformed.pdf'), Buffer.from('not a PDF document\n'));

const ppmBase = path.join(root, 'rendered');
await execFileAsync('pdftoppm', ['-r', '180', '-f', '1', '-l', '1', '-singlefile', path.join(root, 'digital-invoice.pdf'), ppmBase]);
const ppm = await readFile(`${ppmBase}.ppm`);
await writeFile(path.join(root, 'scanned-invoice.pdf'), scannedPdfFromPpm(ppm));
await unlink(`${ppmBase}.ppm`);
console.log(JSON.stringify({ root, fixtures: ['digital-invoice.pdf', 'native-digital-invoice.pdf', 'native-incorrect-total.pdf', 'scanned-invoice.pdf', 'missing-fields.pdf', 'duplicate-invoice.pdf', 'incorrect-total.pdf', 'malformed.pdf'] }));

const fs = require('fs');

const escapePdfText = (value) => value.replace(/([()\\])/g, '\\$1');
const lines = [
  'Invoice number: INV-4C-0001',
  'Supplier: Synthetic Office Supplies Ltd',
  'Supplier tax identifier: TAX-SYN-4C',
  'Invoice date: 2026-11-29',
  'Due date: 2026-12-29',
  'Currency: USD',
  'Purchase order reference: PO-4B-1002',
  'Item: SKU-LIC-01 Software license Qty 4 Unit price 25.00 Line total 100.00',
  'Subtotal: 100.00',
  'Tax: 18.00',
  'Discounts: 0.00',
  'Total amount: 118.00',
];
const stream = 'BT /F1 12 Tf 50 750 Td ' + lines.map((line, index) => `${index ? '0 -48 Td ' : ''}(${escapePdfText(line)}) Tj`).join(' ') + ' ET';
const objects = [
  '<< /Type /Catalog /Pages 2 0 R >>',
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>',
  `<< /Length ${Buffer.byteLength(stream, 'latin1')} >>\nstream\n${stream}\nendstream`,
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
];
let pdf = '%PDF-1.4\n';
const offsets = [0];
objects.forEach((object, index) => {
  offsets.push(Buffer.byteLength(pdf, 'latin1'));
  pdf += `${index + 1} 0 obj\n${object}\nendobj\n`;
});
const xrefOffset = Buffer.byteLength(pdf, 'latin1');
pdf += `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n`;
pdf += offsets.slice(1).map((offset) => `${String(offset).padStart(10, '0')} 00000 n \n`).join('');
pdf += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xrefOffset}\n%%EOF\n`;
fs.writeFileSync('/tmp/unique-digital-invoice.pdf', pdf, 'latin1');

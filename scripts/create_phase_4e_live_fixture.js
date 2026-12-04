const fs = require('fs');
const path = require('path');

const escapePdfText = (value) => String(value).replace(/([()\\])/g, '\\$1');
const buildPdf = (lines) => {
  const stream = 'BT /F1 12 Tf 50 750 Td ' + lines.map((line, index) => `${index ? '0 -42 Td ' : ''}(${escapePdfText(line)}) Tj`).join(' ') + ' ET';
  const objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>',
    `<< /Length ${Buffer.byteLength(stream, 'latin1')} >>\nstream\n${stream}\nendstream`,
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ];
  let pdf = '%PDF-1.4\n';
  const offsets = [0];
  objects.forEach((object, index) => { offsets.push(Buffer.byteLength(pdf, 'latin1')); pdf += `${index + 1} 0 obj\n${object}\nendobj\n`; });
  const xrefOffset = Buffer.byteLength(pdf, 'latin1');
  pdf += `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n`;
  pdf += offsets.slice(1).map((offset) => `${String(offset).padStart(10, '0')} 00000 n \n`).join('');
  pdf += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xrefOffset}\n%%EOF\n`;
  return Buffer.from(pdf, 'latin1');
};

const outputDir = process.argv[2] || 'tests/fixtures/phase-4e-live';
fs.mkdirSync(outputDir, { recursive: true });
const fileName = 'phase-4e-live-matched-invoice.pdf';
const lines = [
  'INVOICE',
  'Invoice #: INV-4E-LIVE-0001',
  'Supplier name: ACME Industrial Supplies Ltd',
  'Tax ID: TAX-ACME-001',
  'Issued: 2026-11-29',
  'Payment due: 2026-12-29',
  'Currency code: USD',
  'PO ref: PO-4D1-1001',
  'SKU | Description | Qty | Unit price | Line total',
  'SKU-HOST-01 | Hosting appliance | 10 | 12.50 | 125.00',
  'SKU-SSD-01 | SSD storage | 5 | 20.00 | 100.00',
  'Subtotal: 225.00',
  'Tax amount: 40.50',
  'Discount: 0.00',
  'Grand total: 265.50',
];
const pdf = buildPdf(lines);
const outputPath = path.join(outputDir, fileName);
fs.writeFileSync(outputPath, pdf);
const manifest = { schema_version: '4E', file_name: fileName, invoice_number: 'INV-4E-LIVE-0001', supplier: 'ACME Industrial Supplies Ltd', supplier_tax_identifier: 'TAX-ACME-001', invoice_date: '2026-11-29', due_date: '2026-12-29', currency: 'USD', purchase_order_reference: 'PO-4D1-1001', subtotal: '225.00', tax: '40.50', discounts: '0.00', total_amount: '265.50', expected_reconciliation: 'matched', expected_approval_state: 'pending', sha256: require('crypto').createHash('sha256').update(pdf).digest('hex') };
fs.writeFileSync(path.join(outputDir, 'manifest.json'), JSON.stringify(manifest, null, 2) + '\n');
console.log(JSON.stringify({ outputPath: path.resolve(outputPath), manifest }));

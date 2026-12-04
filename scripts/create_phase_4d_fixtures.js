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

const outputDir = process.argv[2] || '/tmp/phase-4d';
fs.mkdirSync(outputDir, { recursive: true });
const matched = [
  'Invoice number: INV-4D-MATCH-0001',
  'Supplier: ACME Industrial Supplies Ltd',
  'Supplier tax identifier: TAX-ACME-001',
  'Invoice date: 2026-11-10',
  'Due date: 2026-12-10',
  'Currency: USD',
  'Purchase order reference: PO-4B-1001',
  'Item: SKU-HOST-01 Hosting appliance Qty 10 Unit price 12.50 Line total 125.00',
  'Item: SKU-SSD-01 SSD storage Qty 5 Unit price 20.00 Line total 100.00',
  'Subtotal: 225.00',
  'Tax: 40.50',
  'Discounts: 0.00',
  'Total amount: 265.50',
];
const matchedRetry = matched.map((line) => line.replace('INV-4D-MATCH-0001', 'INV-4D-MATCH-0002'));
const discrepancy = [
  'Invoice number: INV-4D-DISCREPANCY-0001',
  'Supplier: ACME Industrial Supplies Ltd',
  'Supplier tax identifier: TAX-ACME-001',
  'Invoice date: 2026-11-10',
  'Due date: 2026-12-10',
  'Currency: USD',
  'Purchase order reference: PO-4B-1001',
  'Item: SKU-HOST-01 Hosting appliance Qty 10 Unit price 12.50 Line total 125.00',
  'Item: SKU-SSD-01 SSD storage Qty 5 Unit price 21.00 Line total 105.00',
  'Subtotal: 230.00',
  'Tax: 41.40',
  'Discounts: 0.00',
  'Total amount: 271.40',
];
const fixtures = [
  ['phase-4d-matched-invoice.pdf', matched, 'matched', { invoice_number: 'INV-4D-MATCH-0001', supplier_tax_identifier: 'TAX-ACME-001', purchase_order_reference: 'PO-4B-1001', subtotal: '225.00', tax: '40.50', total_amount: '265.50', status: 'matched' }],
  ['phase-4d-matched-retry-invoice.pdf', matchedRetry, 'matched', { invoice_number: 'INV-4D-MATCH-0002', supplier_tax_identifier: 'TAX-ACME-001', purchase_order_reference: 'PO-4B-1001', subtotal: '225.00', tax: '40.50', total_amount: '265.50', status: 'matched' }],
  ['phase-4d-discrepant-invoice.pdf', discrepancy, 'price_mismatch', { invoice_number: 'INV-4D-DISCREPANCY-0001', supplier_tax_identifier: 'TAX-ACME-001', purchase_order_reference: 'PO-4B-1001', subtotal: '230.00', tax: '41.40', total_amount: '271.40', status: 'price_mismatch', review: true }],
];
const manifest = fixtures.map(([name, lines, outcome, groundTruth]) => { fs.writeFileSync(path.join(outputDir, name), buildPdf(lines)); return { file_name: name, expected_outcome: outcome, ground_truth: groundTruth }; });
fs.writeFileSync(path.join(outputDir, 'manifest.json'), JSON.stringify({ schema_version: '4D', fixtures: manifest }, null, 2));
console.log(JSON.stringify(manifest));

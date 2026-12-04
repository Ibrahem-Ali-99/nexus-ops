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

const outputDir = process.argv[2] || 'tests/fixtures/phase-4d-1';
fs.mkdirSync(outputDir, { recursive: true });

// Table-style layout: labels and a compact item table deliberately differ from Phase 4D's line format.
const matchedTable = [
  'INVOICE',
  'Invoice #: INV-4D1-MATCH-0001',
  'Supplier name: ACME Industrial Supplies Ltd',
  'Tax ID: TAX-ACME-001',
  'Issued: 2026-11-20',
  'Payment due: 2026-12-20',
  'Currency code: USD',
  'PO ref: PO-4B-1001',
  'SKU | Description | Qty | Unit price | Line total',
  'SKU-HOST-01 | Hosting appliance | 10 | 12.50 | 125.00',
  'SKU-SSD-01 | SSD storage | 5 | 20.00 | 100.00',
  'Subtotal: 225.00',
  'Tax amount: 40.50',
  'Discount: 0.00',
  'Grand total: 265.50',
];
const discrepantTable = matchedTable.map((line) => line
  .replace('INV-4D1-MATCH-0001', 'INV-4D1-DISCREPANCY-0001')
  .replace('SKU-SSD-01 | SSD storage | 5 | 20.00 | 100.00', 'SKU-SSD-01 | SSD storage | 5 | 21.00 | 105.00')
  .replace('Subtotal: 225.00', 'Subtotal: 230.00')
  .replace('Tax amount: 40.50', 'Tax amount: 41.40')
  .replace('Grand total: 265.50', 'Grand total: 271.40'));

// Multi-line layout: each line item is split across labeled lines and uses a distinct invoice number/hash.
const matchedMultiline = [
  'ACME INDUSTRIAL SUPPLIES LTD',
  'TAX REGISTRATION: TAX-ACME-001',
  'DOCUMENT TYPE: INVOICE',
  'NUMBER: INV-4D1-MATCH-0002',
  'DATE: 2026-11-21',
  'DUE: 2026-12-21',
  'PAYMENT CURRENCY: USD',
  'PURCHASE ORDER: PO-4B-1001',
  'LINE 1 | SKU-HOST-01 | Hosting appliance | QTY 10 | UNIT 12.50 | AMOUNT 125.00',
  'LINE 2 | SKU-SSD-01 | SSD storage | QTY 5 | UNIT 20.00 | AMOUNT 100.00',
  'NET SUBTOTAL 225.00',
  'VAT 40.50',
  'DISCOUNTS 0.00',
  'AMOUNT DUE 265.50',
];
const matchedTableFresh = matchedTable.map((line) => line.replace('INV-4D1-MATCH-0001', 'INV-4D1-MATCH-0003').replace('PO-4B-1001', 'PO-4D1-1001').replace('2026-11-20', '2026-11-22').replace('2026-12-20', '2026-12-22'));
const discrepantTableFresh = discrepantTable.map((line) => line.replace('INV-4D1-DISCREPANCY-0001', 'INV-4D1-DISCREPANCY-0002').replace('PO-4B-1001', 'PO-4D1-1001').replace('2026-11-20', '2026-11-22').replace('2026-12-20', '2026-12-22'));
const matchedMultilineFresh = matchedMultiline.map((line) => line.replace('INV-4D1-MATCH-0002', 'INV-4D1-MATCH-0004').replace('PO-4B-1001', 'PO-4D1-1001').replace('2026-11-21', '2026-11-23').replace('2026-12-21', '2026-12-23'));
const matchedTableR3 = matchedTableFresh.map((line) => line.replace('INV-4D1-MATCH-0003', 'INV-4D1-MATCH-0005').replace('PO-4D1-1001', 'PO-4D1-1002').replace('2026-11-22', '2026-11-24').replace('2026-12-22', '2026-12-24'));
const discrepantTableR3 = discrepantTableFresh.map((line) => line.replace('INV-4D1-DISCREPANCY-0002', 'INV-4D1-DISCREPANCY-0003').replace('2026-11-22', '2026-11-24').replace('2026-12-22', '2026-12-24'));
const matchedMultilineR3 = matchedMultilineFresh.map((line) => line.replace('INV-4D1-MATCH-0004', 'INV-4D1-MATCH-0006').replace('PO-4D1-1001', 'PO-4D1-1003').replace('2026-11-23', '2026-11-25').replace('2026-12-23', '2026-12-25'));

const fixtures = [
  ['phase-4d1-matched-table.pdf', matchedTable, 'matched', { invoice_number: 'INV-4D1-MATCH-0001', supplier_tax_identifier: 'TAX-ACME-001', purchase_order_reference: 'PO-4B-1001', subtotal: '225.00', tax: '40.50', total_amount: '265.50', status: 'matched', layout: 'table' }],
  ['phase-4d1-discrepant-table.pdf', discrepantTable, 'price_mismatch', { invoice_number: 'INV-4D1-DISCREPANCY-0001', supplier_tax_identifier: 'TAX-ACME-001', purchase_order_reference: 'PO-4B-1001', subtotal: '230.00', tax: '41.40', total_amount: '271.40', status: 'price_mismatch', review: true, layout: 'table' }],
  ['phase-4d1-matched-multiline.pdf', matchedMultiline, 'matched', { invoice_number: 'INV-4D1-MATCH-0002', supplier_tax_identifier: 'TAX-ACME-001', purchase_order_reference: 'PO-4B-1001', subtotal: '225.00', tax: '40.50', total_amount: '265.50', status: 'matched', layout: 'multiline' }],
  ['phase-4d1-r2-matched-table.pdf', matchedTableFresh, 'matched', { invoice_number: 'INV-4D1-MATCH-0003', supplier_tax_identifier: 'TAX-ACME-001', purchase_order_reference: 'PO-4D1-1001', subtotal: '225.00', tax: '40.50', total_amount: '265.50', status: 'matched', layout: 'table' }],
  ['phase-4d1-r2-discrepant-table.pdf', discrepantTableFresh, 'price_mismatch', { invoice_number: 'INV-4D1-DISCREPANCY-0002', supplier_tax_identifier: 'TAX-ACME-001', purchase_order_reference: 'PO-4D1-1001', subtotal: '230.00', tax: '41.40', total_amount: '271.40', status: 'price_mismatch', review: true, layout: 'table' }],
  ['phase-4d1-r2-matched-multiline.pdf', matchedMultilineFresh, 'matched', { invoice_number: 'INV-4D1-MATCH-0004', supplier_tax_identifier: 'TAX-ACME-001', purchase_order_reference: 'PO-4D1-1001', subtotal: '225.00', tax: '40.50', total_amount: '265.50', status: 'matched', layout: 'multiline' }],
  ['phase-4d1-r3-matched-table.pdf', matchedTableR3, 'matched', { invoice_number: 'INV-4D1-MATCH-0005', supplier_tax_identifier: 'TAX-ACME-001', purchase_order_reference: 'PO-4D1-1002', subtotal: '225.00', tax: '40.50', total_amount: '265.50', status: 'matched', layout: 'table' }],
  ['phase-4d1-r3-discrepant-table.pdf', discrepantTableR3, 'price_mismatch', { invoice_number: 'INV-4D1-DISCREPANCY-0003', supplier_tax_identifier: 'TAX-ACME-001', purchase_order_reference: 'PO-4D1-1001', subtotal: '230.00', tax: '41.40', total_amount: '271.40', status: 'price_mismatch', review: true, layout: 'table' }],
  ['phase-4d1-r3-matched-multiline.pdf', matchedMultilineR3, 'matched', { invoice_number: 'INV-4D1-MATCH-0006', supplier_tax_identifier: 'TAX-ACME-001', purchase_order_reference: 'PO-4D1-1003', subtotal: '225.00', tax: '40.50', total_amount: '265.50', status: 'matched', layout: 'multiline' }],
];

const manifest = fixtures.map(([fileName, lines, expectedOutcome, groundTruth]) => {
  fs.writeFileSync(path.join(outputDir, fileName), buildPdf(lines));
  return { file_name: fileName, expected_outcome: expectedOutcome, ground_truth: groundTruth };
});
fs.writeFileSync(path.join(outputDir, 'manifest.json'), JSON.stringify({ schema_version: '4D.1', fixtures: manifest }, null, 2));
console.log(JSON.stringify(manifest));

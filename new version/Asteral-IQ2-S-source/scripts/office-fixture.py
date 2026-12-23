#!/usr/bin/env python3
"""A workbook the way Excel writes one, for `Asteral Code --office-test`: shared strings, styles, a merged title, a
table, a shared formula, a formula on another sheet, a chart part and a calculation chain. Standard library only.
Usage: office-fixture.py <folder>  (writes <folder>/excel.xlsx)"""
import sys, zipfile, pathlib
H = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
M = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main'
R = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships'
P = 'http://schemas.openxmlformats.org/package/2006/relationships'
T = 'application/vnd.openxmlformats-officedocument.'
strings = ['Stock', 'Item', 'Cost', 'Double', 'Pens', 'Paper', 'Ink']
s = lambda ref, i, st=0: f'<c r="{ref}" s="{st}" t="s"><v>{i}</v></c>'
n = lambda ref, v, st=1: f'<c r="{ref}" s="{st}"><v>{v}</v></c>'
sheet = (H + f'<worksheet xmlns="{M}" xmlns:r="{R}" xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" mc:Ignorable="x14ac" '
  'xmlns:x14ac="http://schemas.microsoft.com/office/spreadsheetml/2009/9/ac"><dimension ref="A1:C5"/><cols><col min="1" max="1" width="22" customWidth="1"/></cols><sheetData>'
  f'<row r="1" spans="1:3" x14ac:dyDescent="0.2">{s("A1",0,2)}<c r="B1" s="2"/><c r="C1" s="2"/></row>'
  f'<row r="2">{s("A2",1)}{s("B2",2)}{s("C2",3)}</row>'
  f'<row r="3">{s("A3",4)}{n("B3",10)}<c r="C3" s="1"><f t="shared" ref="C3:C5" si="0">B3*2</f><v>20</v></c></row>'
  f'<row r="4">{s("A4",5)}{n("B4",20)}<c r="C4" s="1"><f t="shared" si="0"/><v>40</v></c></row>'
  f'<row r="5">{s("A5",6)}{n("B5",30)}<c r="C5" s="1"><f t="shared" si="0"/><v>60</v></c></row>'
  '</sheetData><mergeCells count="1"><mergeCell ref="A1:C1"/></mergeCells><drawing r:id="rId2"/><tableParts count="1"><tablePart r:id="rId1"/></tableParts></worksheet>')
files = {
 '[Content_Types].xml': H + '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/>'
   + ''.join(f'<Override PartName="{p}" ContentType="{T}{c}+xml"/>' for p, c in [('/xl/workbook.xml','spreadsheetml.sheet.main'),('/xl/worksheets/sheet1.xml','spreadsheetml.worksheet'),('/xl/worksheets/sheet2.xml','spreadsheetml.worksheet'),
     ('/xl/styles.xml','spreadsheetml.styles'),('/xl/sharedStrings.xml','spreadsheetml.sharedStrings'),('/xl/tables/table1.xml','spreadsheetml.table'),('/xl/calcChain.xml','spreadsheetml.calcChain'),
     ('/xl/drawings/drawing1.xml','drawing'),('/xl/charts/chart1.xml','drawingml.chart')]) + '</Types>',
 '_rels/.rels': H + f'<Relationships xmlns="{P}"><Relationship Id="rId1" Type="{R}/officeDocument" Target="xl/workbook.xml"/></Relationships>',
 'xl/workbook.xml': H + f'<workbook xmlns="{M}" xmlns:r="{R}"><sheets><sheet name="Data" sheetId="1" r:id="rId1"/><sheet name="Sum" sheetId="2" r:id="rId2"/></sheets><calcPr calcId="191029"/></workbook>',
 'xl/_rels/workbook.xml.rels': H + f'<Relationships xmlns="{P}">' + ''.join(f'<Relationship Id="rId{i}" Type="{R}/{t}" Target="{f}"/>' for i, t, f in
   [(1,'worksheet','worksheets/sheet1.xml'),(2,'worksheet','worksheets/sheet2.xml'),(3,'styles','styles.xml'),(4,'sharedStrings','sharedStrings.xml'),(5,'calcChain','calcChain.xml')]) + '</Relationships>',
 'xl/worksheets/sheet1.xml': sheet,
 'xl/worksheets/_rels/sheet1.xml.rels': H + f'<Relationships xmlns="{P}"><Relationship Id="rId1" Type="{R}/table" Target="../tables/table1.xml"/><Relationship Id="rId2" Type="{R}/drawing" Target="../drawings/drawing1.xml"/></Relationships>',
 'xl/worksheets/sheet2.xml': H + f'<worksheet xmlns="{M}"><sheetData><row r="1"><c r="A1"><f>SUM(Data!B3:B5)</f><v>60</v></c></row></sheetData></worksheet>',
 'xl/tables/table1.xml': H + f'<table xmlns="{M}" id="1" name="Table1" displayName="Table1" ref="A2:C5" totalsRowShown="0"><autoFilter ref="A2:C5"/><tableColumns count="3"><tableColumn id="1" name="Item"/><tableColumn id="2" name="Cost"/><tableColumn id="3" name="Double"/></tableColumns><tableStyleInfo name="TableStyleMedium2" showRowStripes="1"/></table>',
 'xl/calcChain.xml': H + f'<calcChain xmlns="{M}"><c r="C3" i="1"/><c r="C4"/><c r="C5"/><c r="A1" i="2"/></calcChain>',
 'xl/sharedStrings.xml': H + f'<sst xmlns="{M}" count="7" uniqueCount="7">' + ''.join(f'<si><t>{t}</t></si>' for t in strings) + '</sst>',
 'xl/styles.xml': H + f'<styleSheet xmlns="{M}"><numFmts count="1"><numFmt numFmtId="164" formatCode="&quot;€&quot;#,##0.00"/></numFmts><fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="16"/><name val="Calibri"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border/></borders><cellStyleXfs count="1"><xf/></cellStyleXfs><cellXfs count="3"><xf/><xf numFmtId="164" applyNumberFormat="1"/><xf fontId="1" applyFont="1"/></cellXfs></styleSheet>',
 'xl/drawings/drawing1.xml': H + '<xdr:wsDr xmlns:xdr="http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"/>',
 'xl/charts/chart1.xml': H + '<c:chartSpace xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart"><c:chart><c:plotArea/></c:chart></c:chartSpace>',
}
out = pathlib.Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
with zipfile.ZipFile(out / 'excel.xlsx', 'w', zipfile.ZIP_DEFLATED) as z:
    for k, v in files.items(): z.writestr(k, v)

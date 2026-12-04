"""Create synthetic Ameria-style fixture; no customer data is used."""
from xml.sax.saxutils import escape
from zipfile import ZipFile, ZIP_DEFLATED
from pathlib import Path

rows = {
  2: {'E': ('s', '0')}, 5: {'O': ('inlineStr', 'Currency'), 'Q': ('inlineStr', 'AMD')},
  19: {'D': ('inlineStr', 'Amount in card currency'), 'O': ('inlineStr', 'Transaction details')},
  20: {k: ('inlineStr', v) for k,v in {'A':'Date','B':'Amount','C':'Currency','D':'Credit','F':'Debit'}.items()},
  21: {k: ('inlineStr', v) for k,v in {'A':'01.10.2026','B':'1 000,00','C':'AMD','D':'+ 1 000,00','J':'02.10.2026','O':'Synthetic income'}.items()},
  22: {k: ('inlineStr', v) for k,v in {'A':'03.10.2026','B':'12,34','C':'USD','F':'- 4 800,00','J':'04.10.2026','O':'Synthetic merchant'}.items()},
  23: {'L': ('inlineStr', '10 000,00'), 'O': ('inlineStr', 'Synthetic balance')},
  24: {k: ('inlineStr', v) for k,v in {'A':'05.10.2026','B':'100,00','C':'AMD','F':'- 100,00','J':'05.10.2026','O':'Synthetic purchase'}.items()},
  25: {k: ('inlineStr', v) for k,v in {'A':'06.10.2026','B':'100,00','C':'AMD','J':'06.10.2026','O':'Ապասառեցում (synthetic hold release)'}.items()},
  29: {'A': ('inlineStr', 'TOTAL')}, 30: {'A': ('inlineStr', 'Fee summary'), 'G': ('inlineStr', '100,00')},
}
def sheet_rows(data):
 xmlrows=[]
 for number, cells in sorted(data.items()):
  parts=[]
  for col,(kind,value) in cells.items():
   body=f'<v>{escape(value)}</v>' if kind=='s' else f'<is><t>{escape(value)}</t></is>'
   parts.append(f'<c r="{col}{number}" t="{kind}">{body}</c>')
  xmlrows.append(f'<row r="{number}">'+''.join(parts)+'</row>')
 return ''.join(xmlrows)
ns='http://schemas.openxmlformats.org/spreadsheetml/2006/main'
files={
 '[Content_Types].xml':'<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/sharedStrings.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/></Types>',
 '_rels/.rels':'<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>',
 'xl/workbook.xml':f'<?xml version="1.0"?><workbook xmlns="{ns}" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Statement" sheetId="1" r:id="rId1"/></sheets></workbook>',
 'xl/_rels/workbook.xml.rels':'<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings" Target="sharedStrings.xml"/></Relationships>',
 'xl/sharedStrings.xml':f'<?xml version="1.0"?><sst xmlns="{ns}"><si><t>Ameriabank CJSC</t></si></sst>',
 'xl/worksheets/sheet1.xml':f'<?xml version="1.0"?><worksheet xmlns="{ns}"><sheetData>'+sheet_rows(rows)+'</sheetData></worksheet>',
}
with ZipFile(Path(__file__).with_name('ameria_synthetic.xlsx'),'w',ZIP_DEFLATED) as out:
 for name,content in files.items(): out.writestr(name,content)

# Separate invalid sample checks that unknown unposted rows and missing dates never disappear silently.
rows[26] = {k: ('inlineStr', v) for k,v in {'A':'07.10.2026','B':'1,00','C':'AMD','O':'Unknown non-posting'}.items()}
rows[27] = {k: ('inlineStr', v) for k,v in {'B':'2,00','C':'AMD','F':'- 2,00','O':'Missing date'}.items()}
files['xl/worksheets/sheet1.xml'] = f'<?xml version="1.0"?><worksheet xmlns="{ns}"><sheetData>'+sheet_rows(rows)+'</sheetData></worksheet>'
with ZipFile(Path(__file__).with_name('ameria_errors_synthetic.xlsx'),'w',ZIP_DEFLATED) as out:
 for name,content in files.items(): out.writestr(name,content)

# Holds without postings are informational; a row with a debit remains an expense.
rows[26] = {k: ('inlineStr', v) for k,v in {'A':'07.10.2026','B':'125,00','C':'AMD','J':'07.10.2026','O':'Սառեցում(synthetic hold)'}.items()}
rows[27] = {k: ('inlineStr', v) for k,v in {'A':'08.10.2026','B':'75,00','C':'AMD','F':'- 75,00','O':'Սառեցում (posted transaction)'}.items()}
files['xl/worksheets/sheet1.xml'] = f'<?xml version="1.0"?><worksheet xmlns="{ns}"><sheetData>'+sheet_rows(rows)+'</sheetData></worksheet>'
with ZipFile(Path(__file__).with_name('ameria_holds_synthetic.xlsx'),'w',ZIP_DEFLATED) as out:
 for name,content in files.items(): out.writestr(name,content)

# Account statement uses separate credit/debit columns and account metadata.
account_rows = {
  3: {'A': ('s', '0')},
  5: {'P': ('inlineStr', 'Currency'), 'R': ('inlineStr', 'AMD')},
  17: {'E': ('inlineStr', 'Amount in account currency'), 'O': ('inlineStr', 'Transaction details')},
  18: {k: ('inlineStr', v) for k,v in {'A':'Date','B':'Amount','C':'Currency','E':'Credit','G':'Debit'}.items()},
  19: {k: ('inlineStr', v) for k,v in {'A':'01.10.2026','B':'100,00','C':'AMD','E':'+ 100,00','O':'Transfer of own funds'}.items()},
  20: {'L': ('inlineStr', '100,00'), 'O': ('inlineStr', 'Closing balance')},
  21: {k: ('inlineStr', v) for k,v in {'A':'02.10.2026','B':'80,00','C':'AMD','G':'- 80,00','O':'Transfer of own funds synthetic'}.items()},
  22: {'L': ('inlineStr', '20,00'), 'O': ('inlineStr', 'Closing balance')},
  23: {k: ('inlineStr', v) for k,v in {'A':'03.10.2026','B':'2,00','C':'AMD','G':'- 2,00','O':'Commission'}.items()},
  24: {k: ('inlineStr', v) for k,v in {'A':'04.10.2026','B':'1,00','C':'AMD','E':'+ 1,00','O':'Interest income'}.items()},
  25: {k: ('inlineStr', v) for k,v in {'A':'05.10.2026','B':'50,00','C':'AMD','E':'+ 50,00','O':'PEREVOD V POLZU AMERIABANK PEREVOD SOBSTVENNYH SREDSTV'}.items()},
  29: {'A': ('inlineStr', 'End of statement')},
}
files['xl/worksheets/sheet1.xml'] = f'<?xml version="1.0"?><worksheet xmlns="{ns}"><sheetData>'+sheet_rows(account_rows)+'</sheetData></worksheet>'
with ZipFile(Path(__file__).with_name('ameria_account_synthetic.xlsx'),'w',ZIP_DEFLATED) as out:
 for name,content in files.items(): out.writestr(name,content)

# Synthetic bank/card identity fixtures for Gmail routing. Identifiers are fictitious.
def write_routing_fixture(name, fixture_rows):
 files['xl/worksheets/sheet1.xml'] = f'<?xml version="1.0"?><worksheet xmlns="{ns}"><sheetData>'+sheet_rows(fixture_rows)+'</sheetData></worksheet>'
 with ZipFile(Path(__file__).with_name(name),'w',ZIP_DEFLATED) as out:
  for key,content in files.items(): out.writestr(key,content)
account_rows[4] = {'P': ('inlineStr', 'Account #'), 'R': ('inlineStr', '1111 2222 3333 9100')}
write_routing_fixture('ameria_account_routing_synthetic.xlsx', account_rows)
empty_account = {i: row for i,row in account_rows.items() if i in (3,4,5,17,18)}
empty_account[20] = {'A': ('inlineStr', 'INCOME & BONUSES')}
write_routing_fixture('ameria_empty_routing_synthetic.xlsx', empty_account)
card_rows = {i: row.copy() for i,row in rows.items()}
card_rows[4] = {'O': ('inlineStr', 'Account #'), 'Q': ('inlineStr', '1111 2222 3333 9999')}
card_rows[6] = {'O': ('inlineStr', 'Card number'), 'Q': ('inlineStr', 'MASTER'), 'R': ('inlineStr', 'xxxx xxxx xxxx 0141')}
write_routing_fixture('ameria_card_routing_synthetic.xlsx', card_rows)

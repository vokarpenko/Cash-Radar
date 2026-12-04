"""Generate anonymized ACBA account-statement XLSX test fixtures."""
from pathlib import Path
from xml.sax.saxutils import escape
from zipfile import ZipFile, ZIP_DEFLATED
base = Path(__file__).parent
rows = {
 3: {'B':'ACBA Bank'},
 14: {'B':'ԿԱՏԱՐՎԱԾ ԳՈՐԾԱՐՔՆԵՐԻ ՎԵՐԱԲԵՐՅԱԼ ԱՄՓՈՓ ՏԵՂԵԿԱՏՎՈՒԹՅՈՒՆ (AMD)'},
 15: {'B':'Սկզբնական մնացորդ','D':'Մուտքեր','G':'Ելքեր','Q':'Վերջնական մնացորդ'},
 16: {'B':'1,000.00','D':'+ 100.00','G':'- 50.00','Q':'1,050.00'},
 20: {'B':'Գործարքներ','E':'Գործարքի գումար hաշվի արժույթով','M':'Գործարքի նկարագրություն'},
 21: {'B':'Ամսաթիվ','C':'Գումար','D':'Արժույթ','E':'Մուտք','G':'Ելք'},
 22: {'B':'46296','C':'100','D':'AMD','E':'+ 100.00','G':'0.00','M':'Synthetic income'},
 23: {'B':'46297','C':'50','D':'AMD','E':'0.00','G':'- 50.00','M':'Synthetic expense'},
 24: {'L':'1,050.00','M':'Daily balance'}, 27: {'B':'End of statement'},
}
with ZipFile(base/'acba_synthetic.xlsx') as z:
 files={name:z.read(name) for name in z.namelist()}
ns='http://schemas.openxmlformats.org/spreadsheetml/2006/main'
def save(name):
 body=[]
 for number,cells in sorted(rows.items()):
  cs=''.join(f'<c r="{col}{number}" t="inlineStr"><is><t>{escape(value)}</t></is></c>' for col,value in cells.items())
  body.append(f'<row r="{number}">{cs}</row>')
 files['xl/worksheets/sheet1.xml']=(f'<?xml version="1.0"?><worksheet xmlns="{ns}"><sheetData>'+''.join(body)+'</sheetData></worksheet>').encode()
 with ZipFile(base/name,'w',ZIP_DEFLATED) as z:
  for k,v in files.items():z.writestr(k,v)
save('acba_account_synthetic.xlsx')
rows[16]['Q']='1,051.00'
save('acba_account_unbalanced_synthetic.xlsx')
rows[16]['Q']='1,050.00'
rows[23]['B']='not-a-date'
save('acba_account_bad_date_synthetic.xlsx')

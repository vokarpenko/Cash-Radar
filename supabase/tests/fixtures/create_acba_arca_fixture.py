"""Build a synthetic ARCA-layout workbook from the synthetic VISA fixture."""
from pathlib import Path
from xml.etree import ElementTree as ET
from zipfile import ZIP_DEFLATED, ZipFile

folder = Path(__file__).parent
with ZipFile(folder / 'acba_synthetic.xlsx') as source:
    files = {name: source.read(name) for name in source.namelist()}

ns = {'x': 'http://schemas.openxmlformats.org/spreadsheetml/2006/main'}
ET.register_namespace('', ns['x'])
sheet = ET.fromstring(files['xl/worksheets/sheet1.xml'])
for row in sheet.findall('.//x:row', ns):
    number = int(row.attrib['r'])
    mappings = {
        19: {'AJ': 'AE'},
        24: {'X': 'W', 'AI': 'AD'},
        26: {'X': 'W'},
        27: {'X': 'W', 'AD': 'Z', 'AI': 'AD'},
        28: {'X': 'W'},
    }.get(number, {})
    for cell in row.findall('x:c', ns):
        address = cell.attrib['r']
        column = address.removesuffix(str(number))
        if column in mappings:
            cell.attrib['r'] = mappings[column] + str(number)
    if number == 24:
        cell = ET.SubElement(row, '{%s}c' % ns['x'], {'r': 'Z24', 't': 'inlineStr'})
        text = ET.SubElement(ET.SubElement(cell, '{%s}is' % ns['x']), '{%s}t' % ns['x'])
        text.text = 'Գործարքի վայրը'
def save(name):
    files['xl/worksheets/sheet1.xml'] = ET.tostring(sheet, encoding='utf-8', xml_declaration=True)
    with ZipFile(folder / name, 'w', ZIP_DEFLATED) as output:
        for filename, data in files.items():
            output.writestr(filename, data)

save('acba_arca_synthetic.xlsx')
ending = sheet.find('.//x:c[@r="AE19"]/x:is/x:t', ns)
assert ending is not None
ending.text = '1,048.50'
save('acba_arca_unbalanced_synthetic.xlsx')

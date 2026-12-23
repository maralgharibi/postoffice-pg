import subprocess, re, json, sys
pdf = sys.argv[1]
n = int(re.search(r'Pages:\s+(\d+)', subprocess.run(['pdfinfo', pdf], capture_output=True, text=True).stdout).group(1))
pages = {}
for p in range(1, n + 1):
    t = subprocess.run(['pdftotext', '-f', str(p), '-l', str(p), pdf, '-'], capture_output=True, text=True).stdout
    for m in re.findall(r'QZH(\d{4})Q', t):
        pages.setdefault('_Toc%05d' % int(m), p)
json.dump(pages, open('pages.json', 'w'))
print(len(pages), 'markers found of', n, 'pages')

import sys, importlib, os  # noqa
OUT = os.environ.get('MOCK_OUT', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'out'))  # rendered boards (gitignored)
os.makedirs(OUT, exist_ok=True)
mods = sys.argv[1:] or ['fd']
for m in mods:
    mod = importlib.import_module(m)
    for fname, title, fn in mod.BOARDS:
        html = fn()
        open(os.path.join(OUT, fname + '.dc.html'), 'w').write(html)
        print(fname, len(html))

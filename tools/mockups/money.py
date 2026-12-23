# Money (/:org/money): Today, Outstanding, Receipts, Payment links, Packages, Daily closing, and the Collect payment dialog.
# Today: a payment modal (split tenders, wallet, packages, vouchers, membership, "leave as due" under a named person), an outstanding
# report by responsible person with settled history and "needs closing", daily closing (gross, discounts, net, by method; a closed day
# locks its bookings), package types and issued packages with redemptions, payment methods in master data. Nothing there is lost.
# Added (Sadin, 2026-11-23): numbered receipts by default, IRD PAN-bill mode per clinic; packages only (memberships, vouchers, referrals
# stay off, CMD-14); Fonepay dynamic QR first; manager refunds with a reason, only the owner reopens a closed day.
# Phases: Today, Collect, Outstanding, Packages, Daily closing move onto the new shell in P3; receipts, payment links, Fonepay QR,
# reconciliation and the Collections agent are P5.
import re
from kit import *
from agents import (FD, PR, MG, OW, RO, page, box, centre, two_col as _two_col, banner_ai)
from patients import (th, td, checkbox, zdialog, sheet, inp, sel, seg2, fld, f2, group_title, toast, search as _search)
from cal import dd

ICON.update({
    'plus': 'M12 5v14M5 12h14', 'send': 'M4 12l16-8-6 16-3-7z', 'qr': 'M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h2v2h-2zM18 14h2v2h-2zM14 18h2v2h-2zM18 18h2v2h-2z',
    'cash': 'M3 7h18v10H3zM12 14.5a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5z', 'card': 'M3 6h18v12H3zM3 10h18M7 15h4', 'bank': 'M3 10l9-6 9 6M5 10v8M9 10v8M15 10v8M19 10v8M3 20h18',
    'receipt': 'M6 3h12v18l-3-2-3 2-3-2-3 2zM9 8h6M9 12h6', 'print': 'M6 9V3h12v6M6 18H4v-7h16v7h-2M8 14h8v7H8z', 'download': 'M12 4v12M7 11l5 5 5-5M4 20h16',
    'refund': 'M4 12a8 8 0 1 0 2.4-5.7M4 4v4h4', 'lockday': 'M6 11h12v10H6zM8.5 11V8a3.5 3.5 0 0 1 7 0v3', 'package': 'M3 8l9-5 9 5v8l-9 5-9-5zM3 8l9 5 9-5M12 13v8',
    'chev': 'M9 6l6 6-6 6', 'match': 'M7 7h10M7 7l3-3M7 7l3 3M17 17H7M17 17l-3-3M17 17l-3 3', 'clock': 'M12 7v5l3 2M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18z',
    'msg': 'M4 5h16v11H8l-4 4z', 'whatsapp': 'M4 20l1.3-4A8 8 0 1 1 8 18.7z',
})

NOW = 'Tue 24 Nov'
SUB_FD = 'Lalitpur · Tue 24 Nov · 4:30 pm'


# ---------------------------------------------------------------- shared parts

def two_col(left, right):
    return _two_col(left, right).replace('minmax(0, 1fr) 320px', 'minmax(0, 1fr) 380px', 1)


def mb(title, role, inner, top='', cover='', h=1000, badge=None, minh=0):
    n = {FD: 6, PR: 2, MG: 6, OW: 9, RO: 0}[role] if badge is None else badge
    html = board(title, role, n, page(inner, top), cover=cover, active='Money', h=h)
    cur = int(re.search(r'"height":(\d+)', html).group(1))
    if minh > cur:
        html = html.replace(f'height: {cur}px; overflow: hidden', f'height: {minh}px; overflow: hidden').replace(f'"height":{cur}', f'"height":{minh}')
    return html


TABS = ['Today', 'Outstanding', 'Receipts', 'Payment links', 'Packages', 'Daily closing']


def mtabs(sel_='Today', counts=None):
    counts = counts or {}
    out = []
    for t in TABS:
        on = t == sel_
        c = f' <span style="color: var(--text2); font-weight: 500; font-variant-numeric: tabular-nums">{counts[t]}</span>' if t in counts else ''
        out.append(f'<a href="#" role="tab" aria-selected="{"true" if on else "false"}" style="flex: 0 0 auto; height: 40px; display: inline-flex; align-items: center; gap: 6px; text-decoration: none; white-space: nowrap; '
                   f'font-weight: {600 if on else 500}; color: {"var(--text)" if on else "var(--text2)"}; border-bottom: 2px solid {"#1b1b1b" if on else "transparent"}">{t}{c}</a>')
    return f'<nav role="tablist" aria-label="Money" style="display: flex; gap: 24px; border-bottom: 1px solid var(--line)">{"".join(out)}</nav>'


COUNTS = {'Outstanding': '23', 'Payment links': '3'}


def mhead(sub, role, extra=''):
    right = '' if role == RO else (extra + btn('Collect payment', 'primary', 36, 'plus'))
    return (f'<div style="display: flex; align-items: center; gap: 12px"><div style="flex: 1 1 auto; min-width: 0"><h1 style="margin: 0; font-size: 24px; font-weight: 600; line-height: 1.25">Money</h1>'
            f'<div style="color: var(--text2)">{sub}</div></div><div style="display: flex; gap: 8px; align-items: center">{right}</div></div>')


def mtile(label, value, sub, extra=''):
    return (f'<div style="flex: 1 1 0; min-width: 0; padding: 16px 20px; border-radius: 12px; background: var(--card); border: 1px solid var(--line); display: flex; flex-direction: column; gap: 6px">'
            f'<div style="color: var(--text2); font-size: 12px; font-weight: 500">{label}</div>'
            f'<div style="display: flex; align-items: baseline; gap: 8px"><span style="font-size: 28px; font-weight: 600; font-variant-numeric: tabular-nums; line-height: 1.1">{value}</span>{extra}</div>'
            f'<div style="color: var(--text2); font-size: 12px">{sub}</div></div>')


def tiles(items):
    return f'<div style="display: flex; gap: 12px">{"".join(mtile(*i) for i in items)}</div>'


def table(cols, rows, right=()):
    h = ''.join(th(c, right=i in right) for i, c in enumerate(cols))
    b = ''.join('<tr style="border-top: 1px solid var(--line)">' + ''.join(c if c.startswith('<td') else td(c, right=i in right) for i, c in enumerate(r)) + '</tr>' for r in rows)
    return f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{h}</tr></thead><tbody>{b}</tbody></table>'


def pcell(name, sub):
    return f'<td style="padding: 10px 12px"><a href="#" style="font-weight: 600; text-decoration: none">{name}</a><div style="color: var(--text2); font-size: 12px">{sub}</div></td>'


def method(m):
    ic = {'Cash': 'cash', 'Fonepay QR': 'qr', 'Card': 'card', 'Bank transfer': 'bank', 'Package': 'package', 'Payment link': 'link'}.get(m.split(' ·')[0], 'cash')
    return f'<span style="display: inline-flex; align-items: center; gap: 6px">{svg(ic, 16, 1.8)}{m}</span>'


def small(t):
    return f'<span style="color: var(--text2); font-size: 12px">{t}</span>'


def note(t):
    return f'<div style="padding: 12px 14px; border-radius: 10px; background: var(--body)">{t}</div>'


def warn(t):
    return f'<div role="status" style="padding: 12px 14px; border-radius: 10px; background: #fae19e; color: #4b3900">{t}</div>'


def money_box(inner, pad='16px 8px 8px', gap=10):
    return box('', inner, pad=pad, gap=gap)


def mbanner_paused():
    from kit import banner
    return banner('Agents are paused.', 'The Collections agent is not sending dues reminders. Payments, receipts, QR and payment links all still work.', 'Details')


# ---------------------------------------------------------------- TODAY

TO_COLLECT = [
    ('Suman Khadka', 'P-01287 · Extraction, 18 · Dr. Ritu Joshi', 'NPR 8,000', 'NPR 1,500 earlier due', 'Finished 4:15 pm (ran late)'),
    ('Kiran Basnet', 'P-01190 · Filling, 36 · Dr. Ritu Joshi', 'NPR 4,500', '', 'Finished 12:10 pm'),
    ('Gita Tamang', 'P-01302 · Check-up · Dr. Ritu Joshi', 'NPR 0', 'Package: 2 of 3 check-ups left', 'In chair'),
]

PAYMENTS = [
    ('4:12 pm', 'Hari Bahadur Gurung', 'Scaling and polishing', 'NPR 2,500', 'Fonepay QR', 'Anita Karki', ''),
    ('3:40 pm', 'Pooja Shrestha', 'Earlier due, 14 Aug', 'NPR 2,000', 'Payment link', 'Paid by link', 'agent'),
    ('2:55 pm', 'Anjali Karki', 'Consultation', 'NPR 800', 'Cash', 'Anita Karki', ''),
    ('1:20 pm', 'Nisha Rai', 'Root canal, 46 (1 of 3)', 'NPR 9,000', 'Card · Nabil', 'Anita Karki', ''),
    ('12:30 pm', 'Laxmi Ghimire', 'X-ray, OPG', 'NPR 1,200', 'Cash', 'Anita Karki', ''),
    ('11:05 am', 'Manisha Shakya', 'Crown, 26 (first visit)', 'NPR 12,000', 'Fonepay QR', 'Anita Karki', ''),
]


def collect_rows(role=FD):
    out = ''
    for n, s, amt, extra, when in TO_COLLECT:
        act = '' if role == RO else (btn('Redeem package', 'neutral', 32, 'package') if 'Package' in extra else btn('Collect', 'primary', 32))
        e = f'<div style="margin-top: 4px">{chip(extra, "yellow" if "due" in extra else "gray")}</div>' if extra else ''
        out += (f'<div style="display: flex; gap: 12px; align-items: center; padding: 12px 0; border-top: 1px solid var(--line)"><div style="flex: 1 1 auto; min-width: 0">'
                f'<a href="#" style="font-weight: 600; text-decoration: none">{n}</a><div style="color: var(--text2); font-size: 12px">{s} · {when}</div>{e}</div>'
                f'<span style="font-weight: 600; font-variant-numeric: tabular-nums">{amt}</span>{act}</div>')
    return out


def pay_rows(rows=PAYMENTS, limit=6):
    out = ''
    for t, n, what, amt, m, who, k in rows[:limit]:
        w = chip('Paid by link', 'agent') if k == 'agent' else small(who)
        out += (f'<div style="display: flex; gap: 12px; align-items: flex-start; padding: 10px 0; border-top: 1px solid var(--line)"><span style="flex: 0 0 64px; color: var(--text2); font-variant-numeric: tabular-nums; white-space: nowrap">{t}</span>'
                f'<div style="flex: 1 1 auto; min-width: 0"><div style="display: flex; gap: 8px"><span style="flex: 1 1 auto; min-width: 0; font-weight: 600">{n}</span><span style="flex: 0 0 auto; font-weight: 600; font-variant-numeric: tabular-nums; white-space: nowrap">{amt}</span></div>'
                f'<div style="color: var(--text2); font-size: 12px">{what}</div>'
                f'<div style="display: flex; gap: 6px; align-items: center; margin-top: 4px; font-size: 12px; color: var(--text2); white-space: nowrap">{method(m)}<span>·</span>{w}</div></div></div>')
    return out


def today_tiles():
    return tiles([('Collected today', 'NPR 27,500', 'Cash 2,000 · Fonepay 14,500 · Card 9,000 · Link 2,000'),
                  ('Still to collect today', 'NPR 12,500', '2 finished visits and 1 in the chair'),
                  ('Waiting on payment links', 'NPR 15,850', '3 links sent, not paid yet'),
                  ('Dues collected today', 'NPR 2,000', 'Pooja Shrestha, by link')])


def look_card():
    return box('Needs a look', (
        f'<div style="display: flex; gap: 12px; align-items: center"><span style="flex: 0 0 32px; height: 32px; border-radius: 9999px; background: var(--neutral); display: flex; align-items: center; justify-content: center">{svg("match", 16, 1.8)}</span>'
        f'<div style="flex: 1 1 auto"><div style="font-weight: 600">A Fonepay payment of NPR 3,500 has no visit</div><div style="color: var(--text2)">Paid 2:18 pm from a NIC Asia account ending 4471. It was not made from one of our QR codes.</div></div>'
        f'{btn("Match it", "neutral", 32)}</div>'), right=chip('1', 'yellow'))


def today_inner(role=FD, sub=SUB_FD):
    left = box('To collect now', f'<div style="margin-bottom: -12px">{collect_rows(role)}</div>', right=small('Finished visits not yet paid'))
    right = box('Payments today', f'<div style="margin-bottom: -10px">{pay_rows()}</div>', right='<a href="#" style="font-size: 12px; font-weight: 500">All receipts</a>')
    return mhead(sub, role) + mtabs('Today', COUNTS) + today_tiles() + two_col(left + look_card(), right)


def t_fd():
    return mb('Money · Front desk · Today · P3 · changes', FD, today_inner(), h=1100)


def t_mg():
    closing = box('Daily closing', (f'<div style="display: flex; gap: 12px; align-items: center"><div style="flex: 1 1 auto">'
                                    f'<div style="font-weight: 600">Not closed yet</div><div style="color: var(--text2)">Anita counts the cash after the last visit (6:30 pm). 2 visits still need closing.</div></div>'
                                    f'{btn("Open daily closing", "neutral", 32)}</div>'))
    left = box('To collect now', f'<div style="margin-bottom: -12px">{collect_rows(MG)}</div>', right=small('Finished visits not yet paid')) + look_card()
    right = closing + box('Payments today', f'<div style="margin-bottom: -10px">{pay_rows(limit=4)}</div>', right='<a href="#" style="font-size: 12px; font-weight: 500">All receipts</a>')
    inner = mhead('Lalitpur · Tue 24 Nov · 4:30 pm', MG, btn('Send payment link', 'neutral', 36, 'send')) + mtabs('Today', COUNTS) + today_tiles() + two_col(left, right)
    return mb('Money · Manager · Today · P3 · changes', MG, inner, h=1100)


def t_ow():
    rows = [
        (pcell('Lalitpur', 'Dr. Ritu Joshi, Dr. Anil Sharma, Kabita Lama'), 'NPR 27,500', 'NPR 12,500', 'NPR 28,250', chip('Open', 'gray'), '<td style="padding: 10px 12px; text-align: right"><a href="#">Open</a></td>'),
        (pcell('Baneshwor', 'Dr. Bishal Karki, Kabita Lama'), 'NPR 19,000', 'NPR 3,000', 'NPR 9,850', chip('Open', 'gray'), '<td style="padding: 10px 12px; text-align: right"><a href="#">Open</a></td>'),
        (pcell('Yesterday, both', 'Mon 23 Nov'), 'NPR 61,200', '—', '—', chip('Closed 7:40 pm', 'green'), '<td style="padding: 10px 12px; text-align: right"><a href="#">Summary</a></td>'),
    ]
    tb = money_box(table(['Branch', 'Collected today', 'Still to collect', 'Outstanding (all)', 'Day', ''], rows, right=(1, 2, 3)))
    t = tiles([('Collected today, all branches', 'NPR 46,500', '+12% vs last Tue · Cash 9,500 · Fonepay 24,000 · Card 11,000 · Link 2,000'),
               ('Outstanding, all branches', 'NPR 38,100', '31 patients · 7 older than 60 days'),
               ('Refunds this week', 'NPR 1,500', '1 refund, by Suresh Bhandari'),
               ('Discounts this week', 'NPR 7,800', '9 bookings · 2 above 15%')])
    look = box('Needs a look', (
        f'<div style="display: flex; flex-direction: column; gap: 12px">'
        f'<div style="display: flex; gap: 12px; align-items: center"><div style="flex: 1 1 auto"><div style="font-weight: 600">Baneshwor was NPR 500 short at closing yesterday</div><div style="color: var(--text2)">Kabita Lama: “Gave change from the drawer for a 1,000 note twice.” Closed by Dr. Bishal Karki.</div></div>{btn("See closing", "neutral", 32)}</div>'
        f'<div style="display: flex; gap: 12px; align-items: center; padding-top: 12px; border-top: 1px solid var(--line)"><div style="flex: 1 1 auto"><div style="font-weight: 600">Two discounts above 15% this week</div><div style="color: var(--text2)">Both at Lalitpur, both approved by Suresh Bhandari: family discount and a staff relative.</div></div>{btn("See discounts", "neutral", 32)}</div></div>'))
    inner = mhead('All branches · Tue 24 Nov · 4:30 pm', OW) + mtabs('Today', {'Outstanding': '31'}) + t + tb + look
    return mb('Money · Owner · Today (all branches) · P3 · changes', OW, inner, h=1000)


def t_ro():
    inner = today_inner(RO, 'Lalitpur · Tue 24 Nov · 4:30 pm · read-only')
    return mb('Money · Read-only · Today · P3 · changes', RO, inner, h=1100)


def t_empty():
    steps = ''.join(f'<div style="display: flex; gap: 12px; align-items: center; padding: 12px 0; border-top: 1px solid var(--line)"><span style="flex: 0 0 24px; height: 24px; border-radius: 9999px; background: {"#bce0bb" if d else "var(--neutral)"}; display: flex; align-items: center; justify-content: center">{svg("check", 14, 2.4, "#00490b") if d else ""}</span>'
                    f'<div style="flex: 1 1 auto"><div style="font-weight: 600">{t}</div><div style="color: var(--text2)">{s}</div></div>{a}</div>'
                    for d, t, s, a in ((True, 'Prices on treatments', 'From your treatment list: 34 treatments have a price.', ''),
                                       (False, 'Payment methods', 'Cash and card are on. Add bank transfer or others you take.', btn('Set up', 'neutral', 32)),
                                       (False, 'Fonepay QR', 'Patients scan a QR on your screen or in a link; payments mark themselves paid.', btn('Ask Zunkiree to connect', 'neutral', 32)),
                                       (False, 'Receipts', 'Your PAN and receipt numbering. Turn on PAN bills if you are registered with IRD.', btn('Set up', 'neutral', 32))))
    body = centre('money', 'gray', 'No payments yet', 'Payments show here as soon as the first visit is paid. Set up how you take money first; it takes about five minutes.', '')
    inner = mhead('Bright Smile · Lalitpur · first day', OW) + mtabs('Today') + box('', body) + box('Before the first payment', f'<div style="margin-bottom: -12px">{steps}</div>', right=small('1 of 4 done'))
    return mb('Money · Owner · Empty (new clinic) · P3 · changes', OW, inner, h=1000, badge=0)


def t_loading():
    one = (f'<div style="flex: 1 1 0; padding: 16px 20px; border-radius: 12px; background: var(--card); border: 1px solid var(--line); display: flex; flex-direction: column; gap: 10px">{sk("60%", 12)}{sk("50%", 28)}{sk("85%", 12)}</div>')
    row = f'<div style="display: flex; gap: 12px; align-items: center; padding: 12px 0">{sk("60px", 12)}<div style="flex: 1 1 auto; display: flex; flex-direction: column; gap: 6px">{sk("55%", 14)}{sk("35%", 12)}</div>{sk("80px", 14)}</div>'
    inner = (mhead(SUB_FD, FD) + mtabs('Today') + f'<div aria-busy="true" style="display: flex; gap: 12px">{one * 4}</div>'
             + two_col(box('', sk('30%', 18) + row * 3), box('', sk('40%', 18) + row * 5)))
    return mb('Money · Front desk · Loading · P3 · changes', FD, inner, h=1000)


def t_error():
    err = box('', centre('alert', 'red', 'Today’s payments did not load', 'Nothing has changed, and you can still collect: open the booking from the calendar and take the payment there. Try again in a moment.', btn('Try again', 'neutral')), pad='24px 20px')
    inner = mhead(SUB_FD, FD) + mtabs('Today') + err
    return mb('Money · Front desk · Error · P3 · changes', FD, inner, h=900)


# ---------------------------------------------------------------- COLLECT PAYMENT

def line(label, amount, sub='', bold=False, tone=''):
    s = f'<div style="color: var(--text2); font-size: 12px">{sub}</div>' if sub else ''
    w = 700 if bold else 500
    return (f'<div style="display: flex; gap: 12px; align-items: baseline"><div style="flex: 1 1 auto"><div style="font-weight: {w}">{label}</div>{s}</div>'
            f'<span style="font-weight: {w}; font-variant-numeric: tabular-nums{"; color: " + tone if tone else ""}">{amount}</span></div>')


def methods(on='Fonepay QR'):
    opts = [('Cash', 'cash'), ('Fonepay QR', 'qr'), ('Card', 'card'), ('Bank transfer', 'bank'), ('Payment link', 'link')]
    return ('<div role="radiogroup" aria-label="How they pay" style="display: grid; grid-template-columns: repeat(5, minmax(0, 1fr)); gap: 8px">'
            + ''.join(f'<button type="button" role="radio" aria-checked="{"true" if o == on else "false"}" style="height: 56px; border-radius: 10px; border: {"2px solid #1b1b1b" if o == on else "1px solid var(--line)"}; background: var(--card); '
                      f'display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 4px; font-size: 12px; font-weight: 500">{svg(i, 18, 1.8)}{o}</button>' for o, i in opts) + '</div>')


def receipt_choice(ch='WhatsApp to 98510 23456'):
    return (f'<div style="display: flex; gap: 10px; align-items: center">{checkbox(True)}<span style="flex: 1 1 auto">Send the receipt on {ch}</span>'
            f'<span style="display: inline-flex; gap: 10px; align-items: center">{checkbox(False)}<span>Print</span></span></div>')


def suman_lines():
    return (line('Extraction, upper right wisdom tooth (18)', 'NPR 8,000', 'Today · Dr. Ritu Joshi · Chair 2')
            + line('Earlier due: X-ray and check-up', 'NPR 1,500', '3 Nov · paid NPR 2,000 of NPR 3,500')
            + '<div style="height: 1px; background: var(--line)"></div>' + line('To pay now', 'NPR 9,500', '', True))


def collect_body():
    return (suman_lines() + fld('How they pay', methods())
            + f'<div style="display: flex; gap: 8px; align-items: center"><span style="flex: 1 1 auto">{method("Fonepay QR")} <span style="color: var(--text2)">· NPR 9,500</span></span><a href="#" style="font-weight: 500">Split between methods</a></div>'
            + receipt_choice())


def c_collect():
    d = zdialog('Collect from Suman Khadka', collect_body(), btn('Cancel', 'plain') + btn('Show QR for NPR 9,500', 'primary', 36, 'qr'), 600)
    return mb('Collect payment · Front desk · Choose how · P3 / P5 (QR) · changes', FD, today_inner(), cover=d, h=1100)


def qr(size=200):
    cells = []
    n = 25
    import hashlib
    hsh = hashlib.sha256(b'fonepay-suman-9500').digest() * 3
    for y in range(n):
        for x in range(n):
            finder = (x < 7 and y < 7) or (x >= n - 7 and y < 7) or (x < 7 and y >= n - 7)
            if finder:
                fx, fy = x % (n - 7) if x >= n - 7 else x, y % (n - 7) if y >= n - 7 else y
                on = fx in (0, 6) or fy in (0, 6) or (2 <= fx <= 4 and 2 <= fy <= 4)
            else:
                on = hsh[(y * n + x) % len(hsh)] % 2 == 0
            if on:
                cells.append(f'<rect x="{x}" y="{y}" width="1" height="1"/>')
    return (f'<svg role="img" aria-label="Fonepay QR for NPR 9,500" width="{size}" height="{size}" viewBox="-2 -2 {n + 4} {n + 4}" style="background: #ffffff; border-radius: 12px; border: 1px solid var(--line)">'
            f'<g fill="#1b1b1b">{"".join(cells)}</g></svg>')


def c_qr():
    body = (f'<div style="display: flex; gap: 24px; align-items: center"><div>{qr()}</div><div style="flex: 1 1 auto; display: flex; flex-direction: column; gap: 10px">'
            f'<div style="font-size: 28px; font-weight: 600; font-variant-numeric: tabular-nums">NPR 9,500</div>'
            f'<div style="color: var(--text2)">Suman scans it with any bank app, eSewa or Khalti. Turn the screen towards him, or show it on the desk tablet.</div>'
            f'<div style="display: flex; gap: 8px; align-items: center">{svg("clock", 16, 1.8)}<span>Waiting for payment · QR works for 4:32 more</span></div>'
            f'<div>{btn("Show on the desk tablet", "neutral", 32)}</div></div></div>'
            + note('It marks itself paid when Fonepay confirms, usually within 10 seconds. Don’t take cash for the same amount while the QR is open.'))
    d = zdialog('Fonepay QR · Suman Khadka', body, btn('Choose another way', 'plain') + btn('Cancel QR', 'neutral'), 620)
    return mb('Collect payment · Front desk · Fonepay QR waiting · P5 · new', FD, today_inner(), cover=d, h=1100)


def c_paid():
    body = (centre('check', 'green', 'NPR 9,500 received', 'Fonepay · 4:34 pm · from Suman’s Nabil Bank account. His earlier due is cleared.', '')
            + note(f'<div style="display: flex; gap: 12px; align-items: center"><span style="flex: 0 0 auto">{svg("receipt", 18, 1.8)}</span><span style="flex: 1 1 auto">Receipt <strong>2083/84-1189</strong> sent on WhatsApp</span>{btn("Print", "neutral", 28, "print")}{btn("View", "plain", 28)}</div>'))
    d = zdialog('Paid', body, btn('Book his review', 'neutral') + btn('Done'), 560)
    return mb('Collect payment · Front desk · Paid (receipt sent) · P5 · new', FD, today_inner(), cover=d, h=1100)


def c_split():
    pkg = (f'<div style="padding: 12px 14px; border-radius: 10px; border: 1px solid var(--line); display: flex; gap: 12px; align-items: center">{svg("package", 18, 1.8)}'
           f'<div style="flex: 1 1 auto"><div style="font-weight: 600">Use package: Scaling, 3 visits</div><div style="color: var(--text2); font-size: 12px">1 of 3 left · expires 14 Feb 2027 · covers the scaling (NPR 2,500)</div></div>{chip("Using it", "green")}</div>')
    tend = ''.join(f'<div style="display: flex; gap: 8px; align-items: center">{sel(m, "220px")}{inp(a, w="160px")}<span style="flex: 1 1 auto"></span>{iconbtn("x", "Remove this method", 32)}</div>'
                   for m, a in (('Cash', 'NPR 5,000'), ('Card · Nabil', 'NPR 3,000')))
    due = (f'<div style="display: flex; flex-direction: column; gap: 10px; padding: 12px 14px; border-radius: 10px; background: #fae19e; color: #4b3900">'
           f'<span><strong>NPR 4,200 left unpaid.</strong> It becomes a due on Ramesh’s record, and the Collections agent follows it up.</span>'
           f'{fld("Due under", inp("Ramesh Maharjan (himself)"), "Who promised to pay. Type another name if his employer or a relative pays.")}</div>')
    body = (line('Crown, upper right (14), second visit', 'NPR 12,200', 'Today · Dr. Ritu Joshi · paid NPR 12,000 at the first visit')
            + line('Scaling and polishing', 'NPR 2,500', 'Today · Kabita Lama') + pkg
            + '<div style="height: 1px; background: var(--line)"></div>' + line('To pay now', 'NPR 12,200', 'NPR 14,700 less the package', True)
            + fld('Paid now', tend + '<div><a href="#" style="font-weight: 500">+ Add a method</a></div>') + due + receipt_choice('WhatsApp to 98411 20087'))
    d = zdialog('Collect from Ramesh Maharjan', body, btn('Cancel', 'plain') + btn('Record NPR 8,000, leave NPR 4,200 due'), 640)
    return mb('Collect payment · Front desk · Package, split and part due · P3 · changes', FD, today_inner(), cover=d, h=1100, minh=1180)


def c_failed():
    body = (centre('alert', 'red', 'The QR expired before Suman paid', 'Nothing was taken from his account. If his bank app says it paid, wait a minute: a late Fonepay confirmation still marks the visit paid.', '')
            + note('Still NPR 9,500 to pay. Make a new QR, or choose cash, card or a payment link.'))
    d = zdialog('Fonepay QR · Suman Khadka', body, btn('Choose another way', 'neutral') + btn('New QR', 'primary', 36, 'qr'), 560)
    return mb('Collect payment · Front desk · QR expired · P5 · new', FD, today_inner(), cover=d, h=1100)


# ---------------------------------------------------------------- OUTSTANDING

DUES = [
    ('Ramesh Maharjan', 'P-00872 · himself', 'NPR 6,200', '35 days', '2 visits', ('Reminder 2 sent 21 Nov', 'agent'), 'Link sent, not opened', '31-60'),
    ('Ganesh Bista', 'P-00356 · Bista Traders (employer)', 'NPR 3,500', '64 days', '1 visit', ('Handed to you: says he paid', 'red'), 'Disputed', '61-90'),
    ('Sanjay Manandhar', 'P-00933 · himself', 'NPR 2,000', '12 days', '1 visit', ('Reminder 1 waiting for approval', 'agent'), 'Draft', '0-30'),
    ('Manisha Shakya', 'P-00521 · herself', 'NPR 1,800', '18 days', '1 visit', ('Reminder 1 sent 20 Nov', 'agent'), 'Next on 27 Nov', '0-30'),
    ('Bikash KC', 'P-00710 · his father, Ram KC', 'NPR 9,000', '102 days', '3 visits', ('Stopped: 3 reminders, no reply', 'gray'), 'Call him', '90+'),
    ('Sita Khadka', 'P-01288 · Suman Khadka (family)', 'NPR 1,200', '6 days', '1 visit', ('Waits 7 days after a visit', 'gray'), 'First reminder 25 Nov', '0-30'),
    ('Anita Gurung', 'P-00988 · herself', 'NPR 4,850', '43 days', '2 visits', ('Reminder 2 sent 23 Nov', 'agent'), 'Link opened 23 Nov', '31-60'),
]


def due_rows(role=MG, rows=DUES, sel_=None):
    out = []
    for i, (n, s, amt, age, vis, (st, tone), nxt, b) in enumerate(rows):
        age_chip = chip(age, 'red' if b == '90+' else ('yellow' if b in ('61-90', '31-60') else 'gray'))
        acts = '' if role == RO else btn('Send link', 'neutral', 28, 'send')
        bg = ' style="background: var(--neutral); border-top: 1px solid var(--line)"' if sel_ == i else ' style="border-top: 1px solid var(--line)"'
        out.append(f'<tr{bg}>{pcell(n, s)}{td(amt, right=True)}{td(age_chip)}{td(vis, muted=True)}<td style="padding: 10px 12px">{chip(st, tone)}</td>{td(nxt, muted=True)}<td style="padding: 10px 12px; text-align: right">{acts}</td></tr>')
    h = ''.join(th(c, right=c == 'Owed') for c in ('Patient · due under', 'Owed', 'Oldest', 'For', 'Collections agent', 'Next', ''))
    return f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{h}</tr></thead><tbody>{"".join(out)}</tbody></table>'


def due_tiles():
    return tiles([('Outstanding', 'NPR 28,250', '23 patients at Lalitpur'), ('0-30 days', 'NPR 9,700', '11 patients'),
                  ('31-60 days', 'NPR 11,050', '7 patients'), ('Older than 60 days', 'NPR 7,500', '5 patients · 2 disputed or stopped')])


def due_filters(sel_='Outstanding'):
    v = ''.join(f'<button type="button" aria-pressed="{"true" if f == sel_ else "false"}" style="height: 32px; padding: 0 12px; border-radius: 10px; border: 0; font-weight: 500; background: {"var(--neutral)" if f == sel_ else "transparent"}; color: {"var(--text)" if f == sel_ else "var(--text2)"}">{f}</button>'
                for f in ('Outstanding', 'Needs closing 2', 'Settled'))
    return (f'<div style="display: flex; gap: 8px; align-items: center; padding: 0 12px; flex-wrap: wrap">{v}<span style="flex: 1 1 auto"></span>'
            f'{_search("Search patient, due under, or booking", w="300px")}{dd("Age: all")}{dd("Due under")}{iconbtn("download", "Export CSV", 36)}</div>')


def approvals_card():
    return box('Reminders waiting for you', (
        f'<div style="display: flex; gap: 12px; align-items: flex-start"><div style="flex: 1 1 auto"><div style="display: flex; gap: 6px; align-items: center">{chip("Collections agent", "agent")}<span style="color: var(--text2); font-size: 12px">drafted 9:00 am · level 1</span></div>'
        f'<div style="margin-top: 6px">“Namaste Sanjay, a friendly note from Bright Smile Lalitpur: NPR 2,000 is still due from your visit on 12 Nov. You can pay here: bsm.np/p/7KQ2. Reply if anything is wrong.”</div></div></div>'
        f'<div style="display: flex; gap: 8px">{btn("Approve and send", "primary", 32)}{btn("Edit", "neutral", 32)}{btn("Don’t send", "plain", 32)}</div>'
        f'<div style="color: var(--text2); font-size: 12px">+ 2 more drafts. Reminders go out 10 am to 6 pm, never to a patient who disputed a due.</div>'), right=chip('3', 'yellow'))


def o_mg(cover='', sel_=None):
    inner = (mhead('Lalitpur · what patients still owe', MG, btn('Send payment link', 'neutral', 36, 'send')) + mtabs('Outstanding', COUNTS) + due_tiles()
             + approvals_card() + money_box(due_filters() + due_rows(sel_=sel_)))
    return inner


def o_manager():
    return mb('Outstanding · Manager · Normal · P3 (list) / P5 (agent) · changes', MG, o_mg(), h=1200)


def o_detail():
    vis = ''.join(line(t, a, s) for t, a, s in (('Crown, 14: second visit', 'NPR 4,200', 'Today · Dr. Ritu Joshi'), ('Check-up and X-ray', 'NPR 2,000', '21 Oct · Dr. Ritu Joshi')))
    tl = ''.join(f'<div style="display: flex; gap: 10px"><span style="flex: 0 0 24px; height: 24px; border-radius: 9999px; background: {"var(--agent-muted)" if a else "var(--neutral)"}; color: {"var(--on-agent-muted)" if a else "var(--text)"}; display: flex; align-items: center; justify-content: center">{svg("spark" if a else "msg", 12, 2)}</span>'
                 f'<div style="flex: 1 1 auto"><div>{t}</div><div style="color: var(--text2); font-size: 12px">{w}</div></div></div>'
                 for t, w, a in (('Reminder 2 with a payment link for NPR 2,000, on WhatsApp', 'Collections agent · auto, level 2 · 21 Nov, 10:02 am · delivered, not opened', True),
                                 ('Reminder 1 on WhatsApp', 'Collections agent · approved by Suresh Bhandari · 7 Nov · read', True),
                                 ('Said he would pay at the next visit', 'Call by Anita Karki · 25 Oct', False)))
    acts = btn('Send payment link', 'primary', 32, 'send') + btn('Call', 'neutral', 32) + btn('Mark disputed', 'plain', 32)
    body = (f'<div style="display: flex; gap: 8px; flex-wrap: wrap">{acts}</div>' + group_title('What he owes') + vis
            + '<div style="height: 1px; background: var(--line)"></div>' + line('Total due', 'NPR 6,200', 'Due under: Ramesh Maharjan (himself)', True)
            + group_title('Follow-up') + f'<div style="display: flex; flex-direction: column; gap: 12px">{tl}</div>'
            + note('Today’s NPR 4,200 starts its own reminders after 7 days. The agent stops after reminder 3 and hands it to you. <a href="#">Pause reminders for Ramesh</a>'))
    foot = '<a href="#" style="font-weight: 600">Open patient record</a><span style="flex: 1 1 auto"></span>' + btn('Collect NPR 6,200', 'neutral')
    cover = sheet('Ramesh Maharjan', 'P-00872 · 98411 20087 · Maharjan family', body, foot, 520)
    return mb('Outstanding · Manager · Due detail · P3 / P5 · changes', MG, o_mg(sel_=0), cover=cover, h=1200)


def o_closing():
    rows = [(pcell('Bimala Thapa Magar', 'P-00655'), 'Mon 23 Nov, 3:00 pm', 'Root canal, 25 (visit 1)', 'Dr. Anil Sharma', 'NPR 7,000', chip('Not marked done or paid', 'yellow'), f'<td style="padding: 10px 12px; text-align: right">{btn("Close visit", "neutral", 28)}</td>'),
            (pcell('Kamala Sapkota', 'P-00267'), 'Fri 20 Nov, 11:30 am', 'Denture fitting', 'Dr. Anil Sharma', 'NPR 15,000', chip('Done, not paid, no due', 'yellow'), f'<td style="padding: 10px 12px; text-align: right">{btn("Close visit", "neutral", 28)}</td>')]
    tb = money_box(due_filters('Needs closing 2') + f'<div style="padding: 0 12px">{small("Past visits with no payment and no due. Each one must be paid, left as a due under someone, or marked not done before the day can close.")}</div>'
                   + table(['Patient', 'When', 'Treatment', 'Practitioner', 'At stake', 'State', ''], rows, right=(4,)))
    inner = mhead('Lalitpur · what patients still owe', MG) + mtabs('Outstanding', COUNTS) + due_tiles() + tb
    return mb('Outstanding · Manager · Needs closing · P3 · changes', MG, inner, h=900)


def o_settled():
    rows = [(pcell(n, s), a, d, method(m), w) for n, s, a, d, m, w in (
        ('Suman Khadka', 'P-01287 · himself', 'NPR 1,500', 'Today, 4:34 pm', 'Fonepay QR', 'Anita Karki'),
        ('Pooja Shrestha', 'P-01244 · herself', 'NPR 2,000', 'Today, 3:40 pm', 'Payment link', 'Paid by link · reminder 2'),
        ('Usha Pandey', 'P-00184 · Pandey family', 'NPR 3,000', '20 Nov', 'Cash', 'Kabita Lama'),
        ('Rajan Shrestha', 'P-00402 · Shrestha Builders', 'NPR 18,000', '18 Nov', 'Bank transfer', 'Suresh Bhandari'))]
    tb = money_box(due_filters('Settled') + table(['Patient · due under', 'Amount', 'Settled', 'Paid by', 'Recorded by'], rows, right=(1,))
                   + f'<div style="padding: 8px 12px 0; border-top: 1px solid var(--line); color: var(--text2); font-size: 12px">This month: NPR 41,700 collected from dues · NPR 12,500 of it after a Collections agent reminder · 6 days to collect, on average</div>')
    inner = mhead('Lalitpur · what patients still owe', MG) + mtabs('Outstanding', COUNTS) + due_tiles() + tb
    return mb('Outstanding · Manager · Settled · P3 / P5 · changes', MG, inner, h=900)


def o_fd():
    inner = (mhead('Lalitpur · what patients still owe', FD) + mtabs('Outstanding', COUNTS) + due_tiles()
             + money_box(due_filters() + due_rows(FD)) + f'<div>{small("Reminder drafts are approved by Suresh Bhandari (manager). You can send a payment link or collect at the desk.")}</div>')
    return mb('Outstanding · Front desk · Normal · P3 / P5 · changes', FD, inner, h=1100)


def o_empty():
    body = centre('check', 'green', 'Nobody owes the clinic money', 'Every visit at Lalitpur is paid or closed. Dues show here when a patient leaves part of a bill unpaid.', '')
    inner = mhead('Lalitpur · what patients still owe', MG) + mtabs('Outstanding') + box('', body, pad='40px 20px')
    return mb('Outstanding · Manager · Empty · P3 · changes', MG, inner, h=900)


def o_paused():
    inner = (mhead('Lalitpur · what patients still owe', MG) + mtabs('Outstanding', COUNTS) + due_tiles()
             + money_box(due_filters() + due_rows(rows=[(n, s, a, g, v, (('Paused: reminder waits', 'gray') if t == 'agent' else (st, t)), x, b) for n, s, a, g, v, (st, t), x, b in DUES])))
    return mb('Outstanding · Manager · Agents paused · P5 · changes', MG, inner, top=mbanner_paused(), h=1100)


# ---------------------------------------------------------------- RECEIPTS AND REFUNDS

RECEIPTS = [
    ('2083/84-1189', '4:34 pm', 'Suman Khadka', 'Extraction, 18 · earlier due', 'NPR 9,500', 'Fonepay QR', ('Sent · WhatsApp', 'green')),
    ('2083/84-1188', '4:12 pm', 'Hari Bahadur Gurung', 'Scaling and polishing', 'NPR 2,500', 'Fonepay QR', ('Sent · WhatsApp', 'green')),
    ('2083/84-1186', '3:40 pm', 'Pooja Shrestha', 'Earlier due, 14 Aug', 'NPR 2,000', 'Payment link', ('Sent · SMS', 'green')),
    ('2083/84-1185', '2:55 pm', 'Anjali Karki', 'Consultation', 'NPR 800', 'Cash', ('Printed', 'gray')),
    ('2083/84-1184', '1:20 pm', 'Nisha Rai', 'Root canal, 46 (1 of 3)', 'NPR 9,000', 'Card · Nabil', ('Not delivered: SMS failed', 'red')),
    ('2083/84-1183', '12:30 pm', 'Laxmi Ghimire', 'X-ray, OPG', 'NPR 1,200', 'Cash', ('Sent · SMS', 'green')),
    ('2083/84-1182', '11:05 am', 'Ramesh Maharjan', 'Crown, 14 (part)', 'NPR 12,000', 'Fonepay QR', ('Sent · WhatsApp', 'green')),
    ('2083/84-1179', 'Mon 23 Nov', 'Usha Pandey', 'Refund of 2083/84-1151 · overcharged', '−NPR 1,500', 'Cash', ('Refund · Suresh Bhandari', 'yellow')),
]


def r_list(role=MG, sel_=None):
    rows = ''
    for i, (no, t, n, what, amt, m, (st, tone)) in enumerate(RECEIPTS):
        bg = 'background: var(--neutral); ' if sel_ == i else ''
        rows += (f'<tr style="{bg}border-top: 1px solid var(--line)">{td("<span style=\"font-weight: 600\">" + no + "</span>")}{td(t, muted=True)}{pcell(n, what)}{td(amt, right=True)}{td(method(m))}'
                 f'<td style="padding: 10px 12px">{chip(st, tone)}</td><td style="padding: 10px 12px; text-align: right">{btn("View", "plain", 28)}</td></tr>')
    h = ''.join(th(c, right=c == 'Amount') for c in ('Receipt', 'Time', 'Patient · for', 'Amount', 'Paid by', 'Delivery', ''))
    bar = (f'<div style="display: flex; gap: 8px; align-items: center; padding: 0 12px">{_search("Search receipt number, patient or amount", w="320px")}{dd("Today")}{dd("Paid by")}'
           f'<span style="flex: 1 1 auto"></span>{small("Numbered receipts · PAN 601234567")}{iconbtn("download", "Export", 36)}</div>')
    return money_box(bar + f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{h}</tr></thead><tbody>{rows}</tbody></table>')


def r_inner(role=MG, sel_=None):
    return mhead('Lalitpur · receipts and refunds', role) + mtabs('Receipts', COUNTS) + r_list(role, sel_)


def r_manager():
    return mb('Receipts · Manager · List · P5 · new', MG, r_inner(), h=1000)


def receipt_doc(pan_bill=False):
    head = ('<div style="text-align: center; display: flex; flex-direction: column; gap: 2px"><div style="font-weight: 700; font-size: 17px">Bright Smile Dental Clinic</div>'
            '<div style="color: var(--text2); font-size: 12px">Jawalakhel, Lalitpur · 01-5550123 · PAN 601234567</div>'
            + ('<div style="margin-top: 6px; font-weight: 700">TAX-EXEMPT INVOICE (PAN BILL)</div>' if pan_bill else '<div style="margin-top: 6px; font-weight: 700">RECEIPT</div>') + '</div>')
    meta = (f'<div style="display: grid; grid-template-columns: 1fr 1fr; gap: 4px 16px; font-size: 12px">'
            + ''.join(f'<span style="color: var(--text2)">{k}</span><span style="text-align: right">{v}</span>' for k, v in (
                (('Bill no.', '1189') if pan_bill else ('Receipt no.', '2083/84-1189')), ('Fiscal year', '2083/84') if pan_bill else ('Date', '24 Nov 2026'),
                ('Date (BS)', '2083-08-09') if pan_bill else ('Date (BS)', '2083-08-09'), ('Patient', 'Suman Khadka · P-01287'),
                ('Buyer PAN', '—') if pan_bill else ('Paid by', 'Fonepay QR'), ('Payment', 'Fonepay QR') if pan_bill else ('Received by', 'Anita Karki'))) + '</div>')
    items = ''.join(f'<div style="display: flex; gap: 8px; font-size: 13px"><span style="flex: 1 1 auto">{a}</span><span style="font-variant-numeric: tabular-nums">{b}</span></div>'
                    for a, b in (('Extraction, wisdom tooth (18)', '8,000.00'), ('Earlier due, 3 Nov (2083/84-1121)', '1,500.00')))
    tot = ('<div style="display: flex; gap: 8px; font-weight: 700"><span style="flex: 1 1 auto">Total paid</span><span style="font-variant-numeric: tabular-nums">NPR 9,500.00</span></div>'
           + ('<div style="font-size: 12px; color: var(--text2)">In words: Nine thousand five hundred rupees only. Health services are exempt from VAT.</div>' if pan_bill else '<div style="font-size: 12px; color: var(--text2)">Nothing left to pay. Thank you.</div>'))
    foot = ('<div style="font-size: 12px; color: var(--text2); display: flex; justify-content: space-between"><span>Printed by Anita Karki · 4:35 pm</span><span>Original copy</span></div>' if pan_bill
            else '<div style="font-size: 12px; color: var(--text2); text-align: center">Questions about this receipt: reply on WhatsApp or call 01-5550123.</div>')
    return (f'<div style="width: 340px; box-sizing: border-box; padding: 20px; border-radius: 8px; background: #ffffff; border: 1px solid var(--line); box-shadow: 0 2px 8px rgba(0,0,0,0.08); display: flex; flex-direction: column; gap: 12px">'
            f'{head}<div style="height: 1px; background: var(--line)"></div>{meta}<div style="height: 1px; background: var(--line)"></div>{items}<div style="height: 1px; background: var(--line)"></div>{tot}{foot}</div>')


def r_preview(pan_bill=False, role=MG):
    side = (f'<div style="flex: 1 1 auto; display: flex; flex-direction: column; gap: 12px">'
            + (note('PAN bill mode is on for this clinic (Settings › Payments). Bills are numbered per fiscal year, can’t be edited, and print “Original” once, then “Copy”.') if pan_bill else '')
            + f'<div style="display: flex; gap: 6px">{chip("Sent · WhatsApp", "green")}<span style="color: var(--text2); font-size: 12px">delivered 4:34 pm, read 4:41 pm</span></div>'
            f'<div style="display: flex; flex-direction: column; gap: 8px">{btn("Print", "neutral", 36, "print")}{btn("Send again", "neutral", 36, "send")}{btn("Download PDF", "plain", 36, "download")}</div>'
            + (f'<div style="height: 1px; background: var(--line)"></div><div style="display: flex; flex-direction: column; gap: 6px"><span style="font-weight: 600">Wrong amount or treatment?</span>'
               + (f'<span style="color: var(--text2)">A PAN bill can’t be edited. Cancel it with a reason; a credit note is made and a new bill can be issued.</span><div>{btn("Cancel bill", "neutral", 32)}</div>' if pan_bill else
                  f'<span style="color: var(--text2)">Refund part or all of it. The receipt stays; a refund note is linked to it.</span><div>{btn("Refund", "neutral", 32, "refund")}</div>') + '</div>' if role == MG else '')
            + '</div>')
    body = f'<div style="display: flex; gap: 24px; align-items: flex-start">{receipt_doc(pan_bill)}{side}</div>'
    d = zdialog('PAN bill 1189' if pan_bill else 'Receipt 2083/84-1189', body, btn('Close', 'neutral'), 680)
    t = 'Receipts · Manager · PAN bill (IRD mode) · P5 · new' if pan_bill else 'Receipts · Manager · Receipt · P5 · new'
    return mb(t, MG, r_inner(sel_=1), cover=d, h=1000, minh=1000)


def r_refund():
    body = (f'<div style="display: flex; gap: 8px; align-items: center">{chip("2083/84-1151")}<span style="color: var(--text2)">Usha Pandey · Filling, 16 · NPR 4,500 · cash · 2 Nov</span></div>'
            + fld('Refund', seg2(['All of it', 'Part'], 'Part')) + f2(fld('Amount', inp('NPR 1,500', focus=True), 'Up to NPR 4,500'), fld('Paid back by', sel('Cash from the drawer')))
            + fld('Why', inp('Charged for a two-surface filling; it was one surface.'), 'The patient sees this on the refund note.', req=True)
            + note('A refund note 2083/84-1179 is linked to the receipt and sent to Usha. Cash refunds come out of today’s drawer and show at daily closing. Logged with your name.'))
    d = zdialog('Refund Usha Pandey', body, btn('Cancel', 'plain') + btn('Refund NPR 1,500'), 600)
    return mb('Receipts · Manager · Refund · P5 · new', MG, r_inner(), cover=d, h=1000)


def r_fd_refund():
    body = (f'<div style="display: flex; gap: 12px; align-items: flex-start"><span style="flex: 0 0 auto">{svg("lock", 20, 1.8)}</span><div>Refunds are done by a manager. Suresh Bhandari is on duty today.</div></div>'
            + fld('Ask Suresh to refund', inp('Usha says she was charged for two surfaces; Dr. Joshi did one.'), 'Goes to his Home as a request, with this receipt attached.'))
    d = zdialog('Refund 2083/84-1151', body, btn('Cancel', 'plain') + btn('Send to Suresh'), 560)
    return mb('Receipts · Front desk · Refund needs a manager · P5 · new', FD, r_inner(FD), cover=d, h=1000)


def r_cancel_bill():
    body = (p_('PAN bill 1162 stays in the books marked “Cancelled”. A credit note is made for the full amount. Issue a new bill with the right details after this.')
            + fld('Why', seg2(['Wrong amount', 'Wrong patient', 'Wrong treatment', 'Other'], 'Wrong patient'))
            + fld('Note', inp('Billed to Sita Khadka; it was Suman’s visit.'), req=True)
            + note('Credit note CN-14 · FY 2083/84 · logged with your name and the time. Cancelled bills are listed in the IRD sales register.'))
    d = zdialog('Cancel PAN bill 1162?', body, btn('Keep it', 'plain') + btn('Cancel bill and make credit note'), 600)
    return mb('Receipts · Manager · Cancel a PAN bill · P5 · new', MG, r_inner(), cover=d, h=1000)


def p_(t):
    return f'<p style="margin: 0; color: var(--text2)">{t}</p>'


# ---------------------------------------------------------------- PAYMENT LINKS

LINKS = [
    ('Ramesh Maharjan', 'Due: check-up and X-ray, 21 Oct', 'NPR 2,000', '21 Nov · WhatsApp', ('Sent, not opened', 'gray'), 'Collections agent', 'Expires tonight'),
    ('Anita Gurung', 'Dues: 2 visits', 'NPR 4,850', '23 Nov · WhatsApp', ('Opened 23 Nov', 'yellow'), 'Collections agent', 'Expires 26 Nov'),
    ('Pooja Shrestha', 'Earlier due, 14 Aug', 'NPR 2,000', '23 Nov · SMS', ('Paid today 3:40 pm', 'green'), 'Collections agent', 'Receipt 2083/84-1186'),
    ('Nisha Rai', 'Root canal, 46 (2 of 3), advance', 'NPR 9,000', 'Today · SMS', ('Sent', 'gray'), 'Anita Karki', 'Expires 27 Nov'),
    ('Kiran Basnet', 'Filling, 36', 'NPR 4,500', '18 Nov · WhatsApp', ('Expired', 'red'), 'Anita Karki', 'Paid at the desk later'),
]


def l_inner(role=MG):
    rows = [(pcell(n, w), a, s, f'<td style="padding: 10px 12px">{chip(st, tone)}</td>', (chip(by, 'agent') if 'agent' in by else by), x,
             f'<td style="padding: 10px 12px; text-align: right">{btn("Copy link", "plain", 28)}</td>') for n, w, a, s, (st, tone), by, x in LINKS]
    t = tiles([('Waiting', 'NPR 15,850', '3 links not paid yet'), ('Paid by link this month', 'NPR 38,600', '17 links · 2.1 days to pay, on average'),
               ('Expired this month', '3', '2 paid at the desk later'), ('Fees this month', 'NPR 0', 'Fonepay QR has no fee for the patient')])
    tb = money_box(f'<div style="display: flex; gap: 8px; align-items: center; padding: 0 12px">{_search("Search patient or amount", w="300px")}{dd("State: all")}{dd("Sent by")}</div>'
                   + table(['Patient · for', 'Amount', 'Sent', 'State', 'Sent by', 'Then', ''], rows, right=(1,)))
    return mhead('Lalitpur · links patients pay from their phone (Fonepay QR)', role, btn('Send payment link', 'neutral', 36, 'send') if role != RO else '') + mtabs('Payment links', COUNTS) + t + tb


def l_list():
    return mb('Payment links · Manager · List · P5 · new', MG, l_inner(), h=1000)


def l_create():
    prev = note('<div style="color: var(--text2); font-size: 12px; margin-bottom: 4px">Message · English, as Nisha prefers</div>'
                'Namaste Nisha, Bright Smile Lalitpur: the advance for your next root canal visit (Tue 1 Dec, 9:00 am) is NPR 9,000. Pay here: bsm.np/p/9XM4. It works until Fri 27 Nov.')
    body = (fld('Patient', inp('Nisha Rai · P-01276 · 98140 50938')) + fld('For', sel('Root canal, 46: visit 2 of 3 (booked Tue 1 Dec)'))
            + f2(fld('Amount', inp('NPR 9,000'), 'The visit price; change it for an advance or a part'), fld('Works for', sel('3 days')))
            + fld('Send by', seg2(['WhatsApp, then SMS', 'SMS', 'Copy the link only'], 'WhatsApp, then SMS')) + prev)
    d = zdialog('Send a payment link', body, btn('Cancel', 'plain') + btn('Send link', 'primary', 36, 'send'), 620)
    return mb('Payment links · Front desk · Send a link · P5 · new', FD, l_inner(FD), cover=d, h=1000)


def l_match():
    rows = [(pcell('NPR 3,500', 'Fonepay · 2:18 pm · NIC Asia ****4471 · remark “ganesh”'), '<td style="padding: 10px 12px"><div style="font-weight: 600">Ganesh Bista owes NPR 3,500</div><div style="color: var(--text2); font-size: 12px">Due since 21 Sep · disputed: “says he paid”</div></td>',
             f'<td style="padding: 10px 12px; text-align: right"><div style="display: flex; gap: 8px; justify-content: flex-end">{btn("Match to Ganesh’s due", "primary", 28)}{btn("Other patient", "neutral", 28)}</div></td>'),
            (pcell('NPR 1,000', 'Fonepay · Mon 23 Nov 6:52 pm · Khalti wallet · no remark'), '<td style="padding: 10px 12px"><div style="color: var(--text2)">No due or visit for NPR 1,000 today or yesterday</div></td>',
             f'<td style="padding: 10px 12px; text-align: right"><div style="display: flex; gap: 8px; justify-content: flex-end">{btn("Find a patient", "neutral", 28)}{btn("Not ours: tell Zunkiree", "plain", 28)}</div></td>')]
    tb = money_box(f'<div style="padding: 0 12px">{small("Payments to the clinic’s Fonepay account that didn’t come from one of our QR codes or links: a patient scanned the old printed QR, or typed the amount. Matching makes a receipt.")}</div>'
                   + table(['Payment', 'Best guess', ''], rows))
    inner = mhead('Lalitpur · Fonepay payments to match', MG) + mtabs('Payment links', COUNTS) + tb
    return mb('Payment links · Manager · Match Fonepay payments · P5 · new', MG, inner, h=900)


def l_empty():
    body = centre('qr', 'gray', 'Fonepay isn’t connected yet', 'Payment links and the on-screen QR need the clinic’s Fonepay merchant account. Zunkiree connects it for you; usually within one working day.',
                  btn('Ask Zunkiree to connect Fonepay', 'primary') + btn('What we need from you', 'plain'))
    inner = mhead('Lalitpur · links patients pay from their phone', OW) + mtabs('Payment links') + box('', body, pad='40px 20px')
    return mb('Payment links · Owner · Not connected · P5 · new', OW, inner, h=900)


# ---------------------------------------------------------------- PACKAGES

PKGS = [
    ('Gita Tamang', 'Check-ups in pregnancy, 3', '1 of 3 used', 'NPR 3,000 paid', 'Exp. 28 Feb 2027', ('In use', 'green'), 'Last 18 Sep'),
    ('Ramesh Maharjan', 'Scaling, 3 visits', '2 of 3 used', 'NPR 6,000 paid', 'Exp. 14 Feb 2027', ('In use', 'green'), 'Today'),
    ('Usha Pandey', 'Scaling, 3 visits', '0 of 3 used', 'NPR 6,000 paid', 'Exp. 30 Nov 2026', ('Expires in 6 days', 'yellow'), 'Never used'),
    ('Asmita Maharjan', 'Whitening, 2 sessions', '2 of 2 used', 'NPR 18,000 paid', 'Exp. 1 Jan 2027', ('Used up', 'gray'), '12 Oct'),
    ('Rajan Shrestha', 'Braces review, 12 visits', '7 of 12 used', 'NPR 24,000 of 36,000', 'Exp. 30 Jun 2027', ('In use · NPR 12,000 due', 'yellow'), '5 Nov'),
    ('Kamala Sapkota', 'Scaling, 3 visits', '3 of 3 used', 'NPR 6,000 paid', 'Exp. 2 Sep 2026', ('Used up', 'gray'), '30 Aug'),
]


def k_inner(role=MG, sel_=None):
    t = tiles([('Packages in use', '41', 'at Lalitpur'), ('Sold this month', 'NPR 66,000', '9 packages'), ('Visits left to give', '73', 'worth about NPR 1,64,000'), ('Expiring in 30 days', '4', '9 visits not used')])
    rows = ''
    for i, (n, p, u, paid, e, (st, tone), last) in enumerate(PKGS):
        bg = 'background: var(--neutral); ' if sel_ == i else ''
        rows += (f'<tr style="{bg}border-top: 1px solid var(--line)">{pcell(n, p)}{td(u)}{td(paid, muted=True)}{td(e, muted=True)}<td style="padding: 10px 12px">{chip(st, tone)}</td>{td(last, muted=True)}'
                 f'<td style="padding: 10px 12px; text-align: right">{btn("Open", "plain", 28)}</td></tr>')
    h = ''.join(th(c) for c in ('Patient · package', 'Used', 'Paid', 'Expires', 'State', 'Last used', ''))
    v = ''.join(f'<button type="button" aria-pressed="{"true" if f == "Issued" else "false"}" style="height: 32px; padding: 0 12px; border-radius: 10px; border: 0; font-weight: 500; background: {"var(--neutral)" if f == "Issued" else "transparent"}; color: {"var(--text)" if f == "Issued" else "var(--text2)"}">{f}</button>' for f in ('Issued', 'Package types 6'))
    bar = f'<div style="display: flex; gap: 8px; align-items: center; padding: 0 12px">{v}<span style="flex: 1 1 auto"></span>{_search("Search patient or package", w="280px")}{dd("State: in use")}</div>'
    tb = money_box(bar + f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{h}</tr></thead><tbody>{rows}</tbody></table>')
    right = '' if role == RO else btn('Sell a package', 'neutral', 36, 'package')
    return mhead('Lalitpur · prepaid visits', role, right) + mtabs('Packages', COUNTS) + t + tb


def k_list():
    return mb('Packages · Manager · Issued · P3 · changes', MG, k_inner(), h=1000)


def k_types():
    rows = [(pcell(n, tr), s, p, v, e, f'<td style="padding: 10px 12px">{chip(st, "green" if st == "On sale" else "gray")}</td>', f'<td style="padding: 10px 12px; text-align: right">{btn("Edit", "plain", 28)}</td>')
            for n, tr, s, p, v, e, st in (('Scaling, 3 visits', 'Scaling and polishing', '3', 'NPR 6,000', 'save NPR 1,500', '12 months', 'On sale'),
                                          ('Check-ups in pregnancy, 3', 'Check-up', '3', 'NPR 3,000', 'save NPR 600', '9 months', 'On sale'),
                                          ('Whitening, 2 sessions', 'Teeth whitening', '2', 'NPR 18,000', 'save NPR 4,000', '3 months', 'On sale'),
                                          ('Braces review, 12 visits', 'Orthodontic review', '12', 'NPR 36,000', 'save NPR 6,000', '18 months', 'On sale'),
                                          ('Family scaling, 4 people', 'Scaling and polishing', '4', 'NPR 7,600', 'save NPR 2,400', '6 months', 'On sale'),
                                          ('Kids check-up, 2', 'Check-up', '2', 'NPR 1,600', 'save NPR 200', '12 months', 'Stopped'))]
    v = ''.join(f'<button type="button" aria-pressed="{"true" if f.startswith("Package") else "false"}" style="height: 32px; padding: 0 12px; border-radius: 10px; border: 0; font-weight: 500; background: {"var(--neutral)" if f.startswith("Package") else "transparent"}; color: {"var(--text)" if f.startswith("Package") else "var(--text2)"}">{f}</button>' for f in ('Issued', 'Package types 6'))
    tb = money_box(f'<div style="display: flex; gap: 8px; align-items: center; padding: 0 12px">{v}<span style="flex: 1 1 auto"></span>{btn("New package type", "neutral", 32, "plus")}</div>'
                   + table(['Package · treatment', 'Visits', 'Price', 'Saving', 'Valid for', 'State', ''], rows, right=(2,))
                   + f'<div style="padding: 8px 12px 0; border-top: 1px solid var(--line); color: var(--text2); font-size: 12px">Same at both branches. A stopped package can’t be sold; ones already sold keep working.</div>')
    t = tiles([('Packages in use', '41', 'at Lalitpur'), ('Sold this month', 'NPR 66,000', '9 packages'), ('Visits left to give', '73', 'worth about NPR 1,64,000'), ('Expiring in 30 days', '4', '9 visits not used')])
    inner = mhead('Lalitpur · prepaid visits', MG, btn('Sell a package', 'neutral', 36, 'package')) + mtabs('Packages', COUNTS) + t + tb
    return mb('Packages · Manager · Package types · P3 · changes', MG, inner, h=1000)


def k_sell():
    body = (fld('Patient', inp('Usha Pandey · P-00184 · Pandey family')) + fld('Package', sel('Scaling, 3 visits · NPR 6,000 · 12 months'))
            + f2(fld('Starts', inp('Today, 24 Nov 2026')), fld('Expires', inp('24 Nov 2027'), 'From the package type; a manager can change it'))
            + fld('Paid now', f'<div style="display: flex; gap: 8px">{sel("Fonepay QR", "200px")}{inp("NPR 6,000", w="160px")}</div>', 'Leave part unpaid to make a due')
            + fld('Shared with family', f'<div style="display: flex; gap: 10px; align-items: center">{checkbox(False)}<span>Pandey family can use these visits</span></div>')
            + receipt_choice('WhatsApp to 98030 21177'))
    d = zdialog('Sell a package', body, btn('Cancel', 'plain') + btn('Show QR for NPR 6,000', 'primary', 36, 'qr'), 600)
    return mb('Packages · Front desk · Sell a package · P3 / P5 (QR) · changes', FD, k_inner(FD), cover=d, h=1000, minh=1000)


def k_detail():
    red = ''.join(f'<div style="display: flex; gap: 12px; padding: 10px 0; border-top: 1px solid var(--line)"><span style="flex: 0 0 90px; color: var(--text2)">{d}</span><span style="flex: 1 1 auto">{t}<span style="display: block; color: var(--text2); font-size: 12px">{w}</span></span></div>'
                  for d, t, w in (('Today', 'Scaling and polishing · visit 2 of 3', 'Kabita Lama · Lalitpur · redeemed by Anita Karki'), ('22 Jun', 'Scaling and polishing · visit 1 of 3', 'Kabita Lama · Baneshwor')))
    body = (f'<div style="display: flex; gap: 6px; align-items: center">{chip("In use", "green")}<span style="color: var(--text2)">Sold 14 Feb 2026 at Baneshwor by Kabita Lama · expires 14 Feb 2027</span></div>'
            + '<div role="progressbar" aria-valuenow="2" aria-valuemin="0" aria-valuemax="3" aria-label="Visits used" style="height: 8px; border-radius: 9999px; background: #e2e2e2; overflow: hidden"><div style="width: 66%; height: 100%; background: #1b1b1b"></div></div>'
            + line('Visits used', '2 of 3') + line('Paid', 'NPR 6,000 of NPR 6,000', 'Receipt 2082/83-0412')
            + group_title('Used') + f'<div style="margin-top: -8px">{red}</div>'
            + note('The Follow-up agent reminds Ramesh 30 days before it expires if a visit is left (playbook “package expiry”, when it is on).'))
    foot = btn('Extend expiry', 'neutral') + '<span style="flex: 1 1 auto"></span>' + btn('Refund unused visits', 'plain')
    return mb('Packages · Manager · Package detail · P3 · changes', MG, k_inner(sel_=1), cover=sheet('Scaling, 3 visits · Ramesh Maharjan', 'P-00872', body, foot, 520), h=1000)


# ---------------------------------------------------------------- DAILY CLOSING

def recon(rows, counted=True, short=False):
    out = ''
    for m, exp, cnt, diff in rows:
        c = inp(cnt, w='140px', focus=(m == 'Cash' and not counted)) if m == 'Cash' and not counted else f'<span style="font-variant-numeric: tabular-nums">{cnt}</span>'
        d = chip(diff, 'red' if diff.startswith('−') else ('green' if diff == 'Matches' else 'gray')) if diff else ''
        out += f'<tr style="border-top: 1px solid var(--line)">{td(method(m))}{td(exp, right=True)}<td style="padding: 8px 12px; text-align: right">{c}</td><td style="padding: 8px 12px">{d}</td></tr>'
    h = ''.join(th(c, right=c in ('Expected', 'Counted or settled')) for c in ('Paid by', 'Expected', 'Counted or settled', ''))
    return f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{h}</tr></thead><tbody>{out}</tbody></table>'


CLOSE_ROWS = [('Cash', 'NPR 16,100', 'NPR 16,100', 'Matches'), ('Fonepay QR', 'NPR 24,000', 'NPR 24,000', 'Matches'),
              ('Card · Nabil', 'NPR 9,000', 'NPR 9,000', 'Matches'), ('Payment link', 'NPR 2,000', 'NPR 2,000', 'Matches')]


def summary_box():
    return box('The day in numbers', (
        line('Gross', 'NPR 56,100', '21 visits completed · 2 cancelled · 1 no-show') + line('Discounts', '−NPR 2,800', '3 bookings, all approved')
        + line('Refunds', '−NPR 0', '') + '<div style="height: 1px; background: var(--line)"></div>' + line('Net', 'NPR 53,300', '', True)
        + line('Collected', 'NPR 51,100', 'Net, less NPR 4,200 left as dues, plus NPR 2,000 of earlier dues') + line('Left as dues today', 'NPR 4,200', 'Ramesh Maharjan')))


def d_fd():
    rows = [('Cash', 'Shown after you count', 'NPR 15,600', ''), ('Fonepay QR', 'NPR 24,000', 'NPR 24,000', 'Matches'), ('Card · Nabil', 'NPR 9,000', 'NPR 9,000', 'From the terminal slip'), ('Payment link', 'NPR 2,000', 'NPR 2,000', 'Matches')]
    count = box('Count the cash', (p_('Count the drawer and type the total before you see what it should be. Fonepay and links are checked against Fonepay for you; card from the terminal slip.')
                                   + recon(rows, counted=False) + fld('Note for the manager', inp('Optional', ph=True))
                                   + f'<div style="display: flex; gap: 8px">{btn("Send for closing", "primary")}<span style="color: var(--text2); align-self: center">Suresh Bhandari checks and closes the day.</span></div>'))
    left = count
    right = box('Before the day can close', f'<div style="display: flex; flex-direction: column; gap: 10px"><div style="display: flex; gap: 8px; align-items: center">{svg("check", 16, 2.4, "#00490b")}<span>All 21 visits paid, due or closed</span></div>'
                f'<div style="display: flex; gap: 8px; align-items: center">{svg("check", 16, 2.4, "#00490b")}<span>No QR still open</span></div>'
                f'<div style="display: flex; gap: 8px; align-items: center">{svg("check", 16, 2.4, "#00490b")}<span>Fonepay settlement for today received</span></div></div>') + summary_box()
    inner = mhead('Lalitpur · Tue 24 Nov · 7:05 pm', FD) + mtabs('Daily closing', COUNTS) + two_col(left, right)
    return mb('Daily closing · Front desk · Count the cash · P3 · changes', FD, inner, h=1000)


def d_mg(short=True):
    rows = [('Cash', 'NPR 16,100', 'NPR 15,600', '−NPR 500 short'), ('Fonepay QR', 'NPR 24,000', 'NPR 24,000', 'Matches'), ('Card · Nabil', 'NPR 9,000', 'NPR 9,000', 'Matches'), ('Payment link', 'NPR 2,000', 'NPR 2,000', 'Matches')] if short else CLOSE_ROWS
    why = (fld('Why the cash is short', inp('One NPR 500 note missing. Counted twice with Anita; drawer and desk checked.', focus=True), 'Required to close with a difference. The owner sees it.', req=True)) if short else ''
    left = box('Check and close', (f'<div style="display: flex; gap: 6px; align-items: center">{chip("Counted by Anita Karki, 7:05 pm")}<span style="color: var(--text2); font-size: 12px">note: “—”</span></div>'
                                   + recon(rows) + why
                                   + f'<div style="display: flex; gap: 8px; align-items: center">{btn("Close the day", "primary", 36, "lockday")}{btn("Send back to Anita", "neutral")}</div>'
                                   + small('Closing locks today: bookings, payments and discounts for 24 Nov can’t be changed after this. Only the owner can reopen it.')))
    right = summary_box() + box('Before the day can close', f'<div style="display: flex; gap: 8px; align-items: center">{svg("check", 16, 2.4, "#00490b")}<span>All visits paid, due or closed · no QR open · Fonepay settled</span></div>')
    inner = mhead('Lalitpur · Tue 24 Nov · 7:20 pm', MG) + mtabs('Daily closing', COUNTS) + two_col(left, right)
    t = 'Daily closing · Manager · Close with a cash difference · P3 · changes' if short else 'Daily closing · Manager · Check and close · P3 · changes'
    return mb(t, MG, inner, h=1000)


def d_blocked():
    rows = ''.join(f'<div style="display: flex; gap: 12px; align-items: center; padding: 10px 0; border-top: 1px solid var(--line)"><div style="flex: 1 1 auto"><div style="font-weight: 600">{n}</div><div style="color: var(--text2)">{w}</div></div>{a}</div>'
                   for n, w, a in (('Gita Tamang · 2:00 pm check-up', 'Still “In chair” · package visit not redeemed', btn('Open booking', 'neutral', 28)),
                                   ('Anju Lama · 4:30 pm root canal', 'Marked done, NPR 6,000 not paid or due', btn('Collect', 'neutral', 28)),
                                   ('Fonepay QR for Laxmi Ghimire', 'Opened 6:58 pm, not paid, not cancelled', btn('Cancel QR', 'neutral', 28))))
    left = box('The day can’t close yet', f'<div style="margin-bottom: -10px">{rows}</div>', right=chip('3 to sort', 'yellow'))
    right = summary_box()
    inner = mhead('Lalitpur · Tue 24 Nov · 7:10 pm', MG) + mtabs('Daily closing', COUNTS) + two_col(left, right)
    return mb('Daily closing · Manager · Blocked (open items) · P3 · changes', MG, inner, h=1000)


def d_closed(role=MG):
    hist = ''.join(f'<tr style="border-top: 1px solid var(--line)">{td(d)}{td(n, right=True)}{td(c, muted=True)}<td style="padding: 10px 12px">{chip(df, "red" if df.startswith("−") else "green")}</td>{td(by, muted=True)}<td style="padding: 10px 12px; text-align: right">{btn("Summary", "plain", 28)}</td></tr>'
                   for d, n, c, df, by in (('Mon 23 Nov', 'NPR 61,200', '24 visits', 'Matches', 'Suresh Bhandari · 7:40 pm'), ('Sun 22 Nov', 'NPR 47,900', '19 visits', 'Matches', 'Suresh Bhandari · 7:32 pm'),
                                           ('Fri 20 Nov', 'NPR 52,300', '22 visits', '−NPR 200', 'Suresh Bhandari · 7:55 pm'), ('Thu 19 Nov', 'NPR 58,000', '23 visits', 'Matches', 'Suresh Bhandari · 7:28 pm')))
    h = ''.join(th(c, right=c == 'Net') for c in ('Day', 'Net', 'Visits', 'Cash', 'Closed by', ''))
    reopen = btn('Reopen this day', 'neutral', 32) if role == OW else ''
    banner_ = (f'<div role="status" style="display: flex; align-items: center; gap: 12px; padding: 12px 16px; border-radius: 10px; background: #bce0bb; color: #00490b">{svg("lockday", 18, 1.8)}'
               f'<span style="flex: 1 1 auto"><strong>Tue 24 Nov is closed.</strong> Closed by Suresh Bhandari at 7:24 pm. Cash NPR 15,600 counted (NPR 500 short: “one 500 note missing, counted twice”).</span>{reopen}</div>')
    inner = (mhead('Lalitpur · Tue 24 Nov · closed', role) + mtabs('Daily closing', COUNTS) + banner_ + two_col(summary_box(), box('Closed days', f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{h}</tr></thead><tbody>{hist}</tbody></table>', pad='16px 8px 8px')))
    t = 'Daily closing · Owner · Closed day · P3 · changes' if role == OW else 'Daily closing · Manager · Closed day · P3 · changes'
    return inner, t


def d_closed_mg():
    inner, t = d_closed(MG)
    return mb(t, MG, inner, h=1000)


def d_reopen():
    inner, _ = d_closed(OW)
    body = (p_('Tue 24 Nov at Lalitpur opens for changes again. Everything done while it is open is logged, and it must be closed again by a manager.')
            + fld('Why', inp('Anju Lama’s root canal was billed NPR 6,000; it should be NPR 7,500 (visit 2 includes the X-ray).', focus=True), 'Suresh Bhandari and the audit log see this.', req=True)
            + warn('Receipts already sent stay as they are. A change in amount makes a new receipt or a refund note.'))
    d = zdialog('Reopen Tue 24 Nov?', body, btn('Cancel', 'plain') + btn('Reopen the day'), 600)
    return mb('Daily closing · Owner · Reopen a closed day · P3 · new', OW, inner, cover=d, h=1000)


def d_owner():
    rows = [(pcell('Lalitpur', 'Suresh Bhandari'), 'NPR 53,300', chip('−NPR 500 short', 'red'), chip('Closed 7:24 pm', 'green'), f'<td style="padding: 10px 12px; text-align: right">{btn("Summary", "plain", 28)}</td>'),
            (pcell('Baneshwor', 'Dr. Bishal Karki'), 'NPR 31,850', chip('Matches', 'green'), chip('Counted, not closed', 'yellow'), f'<td style="padding: 10px 12px; text-align: right">{btn("Remind", "plain", 28)}</td>')]
    tb = money_box(table(['Branch', 'Net today', 'Cash', 'Day', ''], rows, right=(1,)))
    t = tiles([('Net today, all branches', 'NPR 85,150', '38 visits'), ('Cash differences this month', '−NPR 1,200', '4 days short, 0 over'), ('Reopened days this month', '1', 'Lalitpur, 12 Nov: “wrong price on a crown”'), ('Days not closed', '0', 'Baneshwor closes after 8 pm')])
    inner = mhead('All branches · Tue 24 Nov · 8:05 pm', OW) + mtabs('Daily closing') + t + tb
    return mb('Daily closing · Owner · All branches · P3 · changes', OW, inner, h=900)


BOARDS = [
    ('MoneyTodayFrontDesk', '', t_fd), ('MoneyTodayFrontDeskLoading', '', t_loading), ('MoneyTodayFrontDeskError', '', t_error),
    ('MoneyTodayManager', '', t_mg), ('MoneyTodayOwner', '', t_ow), ('MoneyTodayOwnerEmpty', '', t_empty), ('MoneyTodayReadOnly', '', t_ro),
    ('MoneyCollect', '', c_collect), ('MoneyCollectQr', '', c_qr), ('MoneyCollectPaid', '', c_paid), ('MoneyCollectExpired', '', c_failed), ('MoneyCollectSplit', '', c_split),
    ('MoneyDuesManager', '', o_manager), ('MoneyDuesDetail', '', o_detail), ('MoneyDuesClosing', '', o_closing), ('MoneyDuesSettled', '', o_settled),
    ('MoneyDuesFrontDesk', '', o_fd), ('MoneyDuesEmpty', '', o_empty), ('MoneyDuesPaused', '', o_paused),
    ('MoneyReceipts', '', r_manager), ('MoneyReceiptView', '', lambda: r_preview(False)), ('MoneyReceiptPanBill', '', lambda: r_preview(True)),
    ('MoneyReceiptRefund', '', r_refund), ('MoneyReceiptRefundFrontDesk', '', r_fd_refund), ('MoneyReceiptCancelBill', '', r_cancel_bill),
    ('MoneyLinks', '', l_list), ('MoneyLinksSend', '', l_create), ('MoneyLinksMatch', '', l_match), ('MoneyLinksNotConnected', '', l_empty),
    ('MoneyPackages', '', k_list), ('MoneyPackageTypes', '', k_types), ('MoneyPackageSell', '', k_sell), ('MoneyPackageDetail', '', k_detail),
    ('MoneyCloseFrontDesk', '', d_fd), ('MoneyCloseBlocked', '', d_blocked), ('MoneyCloseShort', '', d_mg), ('MoneyCloseClosed', '', d_closed_mg),
    ('MoneyCloseReopen', '', d_reopen), ('MoneyCloseOwner', '', d_owner),
]

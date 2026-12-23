# Phone Money (390 wide), owner only (practitioners have no Money). The owner reaches Money from More.
from phone import *
from money import ICON as _I, method, qr  # noqa: F401  (loads the shared icons)


def ptile(label, value, sub):
    return (f'<div style="flex: 1 1 0; min-width: 0; padding: 14px 16px; border-radius: 12px; background: var(--card); border: 1px solid var(--line); display: flex; flex-direction: column; gap: 4px">'
            f'<span style="color: var(--text2); font-size: 12px; font-weight: 500">{label}</span><span style="font-size: 22px; font-weight: 600; font-variant-numeric: tabular-nums">{value}</span>'
            f'<span style="color: var(--text2); font-size: 12px">{sub}</span></div>')


def ptabs(on):
    return ('<nav role="tablist" aria-label="Money" style="display: flex; gap: 20px; overflow: hidden; margin: 0 -16px; padding: 0 16px; border-bottom: 1px solid var(--line)">'
            + ''.join(f'<a href="#" role="tab" aria-selected="{"true" if t == on else "false"}" style="flex: 0 0 auto; height: 44px; display: inline-flex; align-items: center; text-decoration: none; font-weight: {600 if t == on else 500}; '
                      f'color: {"var(--text)" if t == on else "var(--text2)"}; border-bottom: 2px solid {"#1b1b1b" if t == on else "transparent"}">{t}</a>' for t in ('Today', 'Dues', 'Closing', 'Links', 'Packages')) + '</nav>')


def row(left, title, sub, right, chips=''):
    return (f'<a href="#" style="display: flex; gap: 12px; align-items: center; padding: 14px 16px; min-height: 44px; text-decoration: none; color: var(--text); border-top: 1px solid var(--line)">'
            f'{left}<span style="flex: 1 1 auto; min-width: 0"><span style="display: block; font-weight: 600">{title}</span><span style="display: block; color: var(--text2); font-size: 14px">{sub}</span>'
            + (f'<span style="display: flex; gap: 4px; flex-wrap: wrap; margin-top: 6px">{chips}</span>' if chips else '')
            + f'</span><span style="flex: 0 0 auto; font-weight: 600; font-variant-numeric: tabular-nums; white-space: nowrap">{right}</span>{svg("chev", 18, 2, "#6a6a6a")}</a>')


def lst(inner):
    return f'<div style="margin: 0 -16px; background: var(--card); border-bottom: 1px solid var(--line)">{inner}</div>'


def head(sub):
    return f'<div style="display: flex; flex-direction: column; gap: 4px"><h1 style="margin: 0; font-size: 24px; font-weight: 600">Money</h1><p style="margin: 0; color: var(--text2); font-size: 14px">{sub}</p></div>'


def today():
    t = f'<div style="display: flex; gap: 8px">{ptile("Collected today", "NPR 46,500", "+12% vs last Tue")}{ptile("Outstanding", "NPR 38,100", "31 patients")}</div>'
    br = lst(row('', 'Lalitpur', 'Collected · NPR 12,500 still to collect', 'NPR 27,500') + row('', 'Baneshwor', 'Collected · NPR 3,000 still to collect', 'NPR 19,000'))
    look = pcard(chip('Needs a look', 'yellow'), 'yesterday', 'Baneshwor closed NPR 500 short', 'Kabita Lama: “Gave change from the drawer for a 1,000 note twice.” Closed by Dr. Bishal Karki.', '', '', ('See closing',))
    pays = lst(row('', 'Hari Bahadur Gurung', '4:12 pm · Fonepay QR · Lalitpur', 'NPR 2,500') + row('', 'Pooja Shrestha', '3:40 pm · payment link · earlier due', 'NPR 2,000', chip('Paid by link', 'agent'))
               + row('', 'Sabina Nepali', '3:15 pm · cash · Baneshwor', 'NPR 1,500'))
    body = head('All branches · Tue 24 Nov · 4:30 pm') + ptabs('Today') + t + section('By branch', br) + look + section('Latest payments', pays, link('All'))
    return pboard('Money · Owner · Today · Phone · P3 · changes', OWN, body, 'More', back='More', back_title='Money')


def dues():
    t = f'<div style="display: flex; gap: 8px">{ptile("0-30 days", "NPR 13,450", "15 patients")}{ptile("Over 60 days", "NPR 9,900", "7 patients")}</div>'
    rows = lst(row('', 'Bikash KC', '102 days · his father, Ram KC', 'NPR 9,000', chip('Stopped: no reply', 'gray'))
               + row('', 'Ganesh Bista', '64 days · Bista Traders', 'NPR 3,500', chip('Disputed', 'red'))
               + row('', 'Ramesh Maharjan', '35 days · himself', 'NPR 6,200', chip('Reminder 2 sent', 'agent'))
               + row('', 'Anita Gurung', '43 days · herself', 'NPR 4,850', chip('Link opened', 'yellow')))
    appr = pcard(chip('Collections agent', 'agent'), '9:00 am', '3 reminders wait for Suresh', 'Sanjay Manandhar NPR 2,000 and 2 more. Suresh Bhandari approves dues reminders at Lalitpur.', '', '', ('See them',))
    body = head('All branches · NPR 38,100 owed by 31 patients') + ptabs('Dues') + t + appr + section('Oldest first', rows)
    return pboard('Money · Owner · Dues · Phone · P3 / P5 · changes', OWN, body, 'More', back='More', back_title='Money')


def closing():
    lal = pcard(chip('Closed 7:24 pm', 'green') + chip('NPR 500 short', 'red'), 'Lalitpur', 'Net NPR 53,300', 'Cash NPR 15,600 counted, NPR 16,100 expected. Suresh: “One NPR 500 note missing. Counted twice with Anita; drawer and desk checked.”', '', '', ('Summary', 'Reopen'))
    ban = pcard(chip('Counted, not closed', 'yellow'), 'Baneshwor', 'Net NPR 31,850', 'Cash matches. Dr. Bishal Karki closes after the last visit at 8:00 pm.', '', '', ('Remind',))
    body = head('Tue 24 Nov · 8:05 pm') + ptabs('Closing') + f'<div style="display: flex; gap: 8px">{ptile("Net today", "NPR 85,150", "38 visits")}{ptile("Cash this month", "−NPR 1,200", "4 days short")}</div>' + lal + ban
    return pboard('Money · Owner · Daily closing · Phone · P3 · changes', OWN, body, 'More', back='More', back_title='Money')


def reopen_sheet():
    sheet = (f'<div style="position: absolute; inset: 0; background: rgba(0,0,0,0.32); z-index: 10; display: flex; align-items: flex-end">'
             f'<div role="dialog" aria-modal="true" aria-labelledby="rs" style="width: 100%; box-sizing: border-box; padding: 8px 16px 32px; border-radius: 16px 16px 0 0; background: var(--card); display: flex; flex-direction: column; gap: 16px">'
             f'<div style="align-self: center; width: 40px; height: 4px; border-radius: 9999px; background: #c6c6c6"></div>'
             f'<h2 id="rs" style="margin: 0; font-size: 20px; font-weight: 600">Reopen Tue 24 Nov at Lalitpur?</h2>'
             f'<div style="color: var(--text2); font-size: 15px">It opens for changes again; everything done is logged, and a manager must close it again.</div>'
             f'<label style="display: flex; flex-direction: column; gap: 6px"><span style="font-weight: 600">Why <span style="color: var(--text2); font-weight: 400">(required)</span></span>'
             f'<span style="min-height: 72px; box-sizing: border-box; padding: 12px 14px; border-radius: 10px; border: 2px solid #1b1b1b; font-size: 16px">Anju Lama’s root canal should be NPR 7,500, not 6,000.</span></label>'
             f'{pbtn("Reopen the day", "primary", True)}{pbtn("Cancel", "neutral", True)}</div></div>')
    body = head('Tue 24 Nov · 8:05 pm') + ptabs('Closing')
    return pboard('Money · Owner · Reopen a day (sheet) · Phone · P3 · new', OWN, body, 'More', back='More', back_title='Money', cover=sheet)


BOARDS = [('PhoneMoneyOwnerToday', '', today), ('PhoneMoneyOwnerDues', '', dues), ('PhoneMoneyOwnerClosing', '', closing), ('PhoneMoneyOwnerReopen', '', reopen_sheet)]

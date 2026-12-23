# Phone Reports (390 wide). Owner: Reports from More (the briefing opens from the 8:00 am notification), Ask, Clinic numbers.
# Practitioner: My numbers from More. Front desk has no Reports. Same data as reports.py ("now" Wed 25 Nov 2026, 8:20 am).
from phone import *
from phone_money import ptile
import reports  # noqa: F401  (loads the shared icons)

ADV = chip("Owner's advisor", 'agent')


def head(title, sub):
    return f'<div style="display: flex; flex-direction: column; gap: 4px"><h1 style="margin: 0; font-size: 24px; font-weight: 600">{title}</h1><p style="margin: 0; color: var(--text2); font-size: 14px">{sub}</p></div>'


def tabs(on, items=('Briefing', 'Ask', 'Numbers', 'Reports')):
    return ('<nav role="tablist" aria-label="Reports" style="display: flex; gap: 20px; overflow: hidden; margin: 0 -16px; padding: 0 16px; border-bottom: 1px solid var(--line)">'
            + ''.join(f'<a href="#" role="tab" aria-selected="{"true" if t == on else "false"}" style="flex: 0 0 auto; height: 44px; display: inline-flex; align-items: center; text-decoration: none; font-weight: {600 if t == on else 500}; '
                      f'color: {"var(--text)" if t == on else "var(--text2)"}; border-bottom: 2px solid {"#1b1b1b" if t == on else "transparent"}">{t}</a>' for t in items) + '</nav>')


def src(t):
    return (f'<a href="#" style="display: inline-flex; align-items: center; gap: 4px; min-height: 32px; padding: 0 10px; border-radius: 8px; background: var(--neutral); color: var(--text); '
            f'text-decoration: none; font-size: 13px; font-weight: 500">{svg("doc", 12, 2)}{t}</a>')


def item(n, tone, title, what, todo, sources, who):
    t = {'red': chip('Act this week', 'red'), 'yellow': chip('Needs a look', 'yellow'), 'green': chip('Going well', 'green')}[tone]
    acts = (f'<div style="display: flex; flex-direction: column; gap: 8px">{pbtn("Send task to " + who, "primary", True)}'
            f'<div style="display: flex; gap: 8px">{pbtn("Edit", "neutral")}{pbtn("Dismiss", "plain")}</div></div>') if who else ''
    d = f'<div style="font-size: 15px"><b>What to do:</b> {todo}</div>' if todo else ''
    return (f'<article style="border-radius: 12px; border: 1px solid var(--line); background: var(--card); padding: 16px; display: flex; flex-direction: column; gap: 10px">'
            f'<div style="display: flex; gap: 6px; align-items: center"><span style="color: var(--text2); font-size: 12px">{n}</span>{t}</div>'
            f'<h3 style="margin: 0; font-size: 17px; font-weight: 700; line-height: 1.35">{title}</h3><div style="font-size: 15px">{what}</div>{d}'
            f'<div style="display: flex; gap: 6px; flex-wrap: wrap">{"".join(src(s) for s in sources)}</div>{acts}</article>')


ITEMS = [
    ('1 of 4', 'red', 'Baneshwor took 18% less last week', 'NPR 372,100 against NPR 453,800. Dr. Nabin Bista was on leave Wed and Thu and his 19 bookings were not moved: 11 cancelled, 8 not rebooked.',
     'Mina Gurung calls the 8 patients this week.', ['19 bookings, 18–19 Nov', 'Payments'], 'Mina Gurung'),
    ('2 of 4', 'yellow', 'Discounts at Lalitpur were three times the usual', '14 discounts, NPR 38,600. 9 are "Family 15%" on patients not linked to a family.',
     'Suresh Bhandari checks the 9.', ['14 discounts'], 'Suresh Bhandari'),
]


def brief_body():
    h = (f'<div style="display: flex; flex-direction: column; gap: 6px"><div style="display: flex; gap: 6px; align-items: center">{ADV}<span style="color: var(--text2); font-size: 12px">All branches · 8:00 am</span></div>'
         f'<h2 style="margin: 0; font-size: 20px; font-weight: 600">Good morning. Last week in four points.</h2></div>')
    more = f'<a href="#" style="display: flex; align-items: center; justify-content: center; min-height: 44px; font-weight: 500">2 more points{svg("down", 16, 2)}</a>'
    return head('Reports', 'Wed 25 Nov') + tabs('Briefing') + h + ''.join(item(*i) for i in ITEMS) + more


def brief():
    return pboard("Reports · Owner · Today's briefing · Phone · P4 · new", OWN, brief_body(), 'More', back='More', back_title='Reports')


def task_sheet():
    sh = (f'<div style="position: absolute; inset: 0; background: rgba(0,0,0,0.32); z-index: 10; display: flex; align-items: flex-end">'
          f'<div role="dialog" aria-modal="true" aria-labelledby="ts" style="width: 100%; box-sizing: border-box; padding: 8px 16px 32px; border-radius: 16px 16px 0 0; background: var(--card); display: flex; flex-direction: column; gap: 14px">'
          f'<div style="align-self: center; width: 40px; height: 4px; border-radius: 9999px; background: #c6c6c6"></div>'
          f'<h2 id="ts" style="margin: 0; font-size: 20px; font-weight: 600">Edit the task for Mina Gurung</h2>'
          f'<div>{chip("Owner\'s advisor drafted", "agent")}</div>'
          f'<label style="display: flex; flex-direction: column; gap: 6px"><span style="font-weight: 500">Task</span><div style="min-height: 112px; box-sizing: border-box; padding: 12px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16); font-size: 16px">'
          f'Call the 8 patients whose bookings with Dr. Nabin Bista on 18–19 Nov were not moved, and offer them a time this week or next.</div></label>'
          f'<div style="display: flex; justify-content: space-between; align-items: center; min-height: 44px"><span style="font-weight: 500">Due</span><span>Fri 27 Nov {svg("chev", 16, 2, "#6a6a6a")}</span></div>'
          f'<div style="color: var(--text2); font-size: 14px">8 patients attached. Mina gets it on her Home. Nobody is contacted until she calls.</div>'
          f'{pbtn("Send task", "primary", True)}{pbtn("Cancel", "neutral", True)}</div></div>')
    return pboard('Reports · Owner · Edit the task (sheet) · Phone · P4 · new', OWN, brief_body(), 'More', back='More', back_title='Reports', cover=sh)


def ask():
    q = (f'<div style="align-self: flex-end; max-width: 85%; padding: 10px 14px; border-radius: 12px; background: var(--neutral); font-size: 15px">Why was revenue down last week at Baneshwor?'
         f'<div style="color: var(--text2); font-size: 12px; margin-top: 2px">8:24 am</div></div>')
    a = (f'<article style="border-radius: 12px; border: 1px solid var(--line); background: var(--card); padding: 16px; display: flex; flex-direction: column; gap: 10px; font-size: 15px">'
         f'<div>{ADV}</div><p style="margin: 0">Revenue at Baneshwor was <b>NPR 372,100</b>, down <b>NPR 81,700</b> (18%).</p>'
         f'<ol style="margin: 0; padding-left: 20px; display: flex; flex-direction: column; gap: 4px"><li><b>Dr. Nabin Bista on leave 18–19 Nov</b>, bookings not moved. About NPR 61,000.</li>'
         f'<li><b>Fewer new patients:</b> 14, usually 20. About NPR 14,000.</li><li><b>Four no-shows</b> on Friday afternoon. About NPR 6,700.</li></ol>'
         f'<div style="display: flex; gap: 6px; flex-wrap: wrap">{src("19 bookings")}{src("New patients")}{src("4 no-shows")}</div>'
         f'{pbtn("Show the 8 not rebooked", "neutral", True)}</article>')
    box_ = (f'<div style="display: flex; gap: 8px; align-items: center; padding: 6px 6px 6px 14px; border-radius: 12px; background: var(--card); border: 1px solid rgba(0,0,0,0.16)">'
            f'<span style="color: var(--agent)">{svg("spark", 18, 1.8)}</span><span style="flex: 1 1 auto; color: #6a6a6a">Ask a question</span>{pbtn("Ask")}</div>')
    body = head('Reports', 'All branches') + tabs('Ask') + q + a + box_
    return pboard('Reports · Owner · Ask, answer with sources · Phone · P4 · new', OWN, body, 'More', back='More', back_title='Reports')


def numbers():
    t = (f'<div style="display: grid; grid-template-columns: 1fr 1fr; gap: 8px">{ptile("Revenue", "NPR 3,641,800", "+1% vs 1–24 Oct")}{ptile("Visits", "1,103", "−2%")}'
         f'{ptile("New patients", "181", "−8%")}{ptile("No-show rate", "6.7%", "11.0% before the agent")}</div>'
         f'<div style="display: flex">{ptile("Handled by agents", "61%", "of patient messages, no staff needed")}</div>')
    rows = ''.join(f'<div style="display: flex; gap: 12px; padding: 12px 16px; min-height: 44px; border-top: 1px solid var(--line); font-size: 15px"><span style="flex: 1 1 auto; font-weight: 500">{b}</span>'
                   f'<span style="font-variant-numeric: tabular-nums">{r}</span><span style="flex: 0 0 48px; text-align: right; color: var(--text2); font-variant-numeric: tabular-nums">{c}</span></div>'
                   for b, r, c in [('Lalitpur', 'NPR 2,155,300', '+6%'), ('Baneshwor', 'NPR 1,486,500', '−7%')])
    br = section('Branches', f'<div style="margin: 0 -16px; background: var(--card); border-bottom: 1px solid var(--line)">{rows}</div>')
    rng = (f'<button type="button" style="align-self: flex-start; display: inline-flex; align-items: center; gap: 6px; height: 44px; padding: 0 14px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16); background: var(--card); font-weight: 500">'
           f'{svg("clock", 16, 1.8)}This month · 1–24 Nov{svg("down", 14, 2)}</button>')
    note = '<div style="color: var(--text2); font-size: 14px">Charts and the full reports are easier on a computer. <a href="#">Email me the link</a></div>'
    body = head('Reports', 'All branches') + tabs('Numbers') + rng + t + br + note
    return pboard('Reports · Owner · Clinic numbers · Phone · P3 · new', OWN, body, 'More', back='More', back_title='Reports')


def mine():
    t = (f'<div style="display: grid; grid-template-columns: 1fr 1fr; gap: 8px">{ptile("Patients seen", "142", "+8% vs 1–24 Oct")}{ptile("Treatment value", "NPR 812,400", "not your pay")}'
         f'{ptile("No-shows", "4.9%", "clinic 5.8%")}{ptile("Your score", "86", "out of 100")}</div>')
    sc = ''.join(f'<div style="display: flex; gap: 12px; align-items: center; padding: 12px 16px; min-height: 44px; border-top: 1px solid var(--line); font-size: 15px"><span style="flex: 1 1 auto">{n}</span>'
                 f'<span style="font-weight: 600; font-variant-numeric: tabular-nums">{v}</span></div>' for n, v in
                 [('Patients seen', '27 of 30'), ('Treatment value', '28 of 30'), ('Plans completed', '15 of 20'), ('No-shows', '7 of 10'), ('Notes signed on time', '9 of 10')])
    body = (head('My numbers', 'Dr. Ritu Joshi · Lalitpur · 1–24 Nov') + t
            + section('Your score', f'<div style="margin: 0 -16px; background: var(--card); border-bottom: 1px solid var(--line)">{sc}</div>')
            + '<div style="color: var(--text2); font-size: 14px">Only you, the managers and the owner see these numbers. Your pay is in My work › Payslips.</div>')
    return pboard('Reports · Practitioner · My numbers · Phone · P3 · new', PRAC, body, 'More', back='More', back_title='My numbers')


BOARDS = [('PhoneRepBrief', '', brief), ('PhoneRepTask', '', task_sheet), ('PhoneRepAsk', '', ask), ('PhoneRepNumbers', '', numbers), ('PhoneRepMine', '', mine)]

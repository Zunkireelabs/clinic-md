# Reports (/:org/reports): Briefings, Ask, Clinic numbers, the report list, agent reports. Phone boards are in phone_reports.py.
# Today (origin/main): a Reports catalogue (Daily, Treatment revenue, Discounts, Outstanding, Performance, Attendance, Attendance
# calendar, Transfers, Referrals) for manager, admin and admin_viewer; the dashboard's charts (KPIs, booking pipeline, dentist use).
# Decided (Sadin, 2026-11-25): owner, manager and read-only open Reports; practitioners see only "My numbers"; front desk has none.
# The Owner's advisor briefing comes in the app + a phone notification at 8:00 am Nepal time; history in Briefings; no SMS/WhatsApp.
# Catalogue trimmed and regrouped: Sales (Daily, Treatment revenue, Discounts, Payments by method), Team (Performance, Attendance
# summary), Patients (New vs returning, No-shows, Referral sources); Transfers and the attendance calendar leave (Team has them);
# Outstanding and Daily closing live in Money. Every report exports to Excel. Clinic numbers: five headline numbers and three charts,
# with a branch comparison in All branches.
# "Now" is Wed 25 Nov 2026, 8:20 am. "Last week" is Sun 15 – Sat 21 Nov. All names and amounts are made up.
import re
from kit import *
from agents import (FD, PR, MG, OW, RO, page, box, badge, dialog, switch, error_box, skel_box, skel_tiles, skel_rows, banner_ai)
from patients import th, td, toast, zdialog, checkbox
from cal import dd

ICON.update({
    'download': 'M12 4v12M7 11l5 5 5-5M4 20h16', 'chev': 'M9 6l6 6-6 6', 'left': 'M15 6l-6 6 6 6', 'send': 'M4 12l16-8-6 16-2-7z',
    'doc': 'M6 3h9l4 4v14H6zM14 3v5h5M9 13h6M9 17h6', 'task': 'M9 11l3 3 8-8M20 12v7H4V5h11', 'bell': 'M6 16V11a6 6 0 0 1 12 0v5l2 2H4zM10 20h4',
    'clock': 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 7v5l3 2', 'arrow': 'M5 12h14M13 6l6 6-6 6',
})

T = 'Reports'
ADV = chip("Owner's advisor", 'agent')
NOW = 'Wed 25 Nov 2026'


def rb(title, role, inner, top='', cover='', h=1000, badge_n=None):
    n = {FD: 6, PR: 2, MG: 6, OW: 9, RO: 0}[role] if badge_n is None else badge_n
    return board(title, role, n, page(inner, top), cover=cover, active='Reports', h=h)


def tabs_bar(sel):
    items = ['Briefings', 'Ask', 'Clinic numbers', 'Reports', 'Agents']
    out = []
    for t in items:
        on = t == sel
        out.append(f'<a href="#" role="tab" aria-selected="{"true" if on else "false"}" style="flex: 0 0 auto; height: 40px; display: inline-flex; align-items: center; '
                   f'text-decoration: none; white-space: nowrap; font-weight: {600 if on else 500}; color: {"var(--text)" if on else "var(--text2)"}; '
                   f'border-bottom: 2px solid {"#1b1b1b" if on else "transparent"}">{t}</a>')
    return f'<div role="tablist" aria-label="Reports" style="display: flex; gap: 24px; border-bottom: 1px solid var(--line); margin-top: -8px">{"".join(out)}</div>'


def head(title, sub, right=''):
    return (f'<div style="display: flex; align-items: center; gap: 12px"><div style="flex: 1 1 auto; min-width: 0"><h1 style="margin: 0; font-size: 24px; font-weight: 600; line-height: 1.25">{title}</h1>'
            f'<div style="color: var(--text2)">{sub}</div></div><div style="display: flex; gap: 8px; align-items: center">{right}</div></div>')


def crumb(parts):
    return f'<nav aria-label="Breadcrumb" style="font-size: 12px; color: var(--text2); margin-bottom: -16px">{" / ".join(parts)}</nav>'


def note(text, tone='gray'):
    bg = {'gray': 'var(--neutral)', 'agent': 'var(--agent-muted)'}[tone]
    return f'<div style="padding: 10px 14px; border-radius: 10px; background: {bg}; display: flex; gap: 10px; align-items: flex-start">{text}</div>'


def src(t):
    return (f'<a href="#" style="display: inline-flex; align-items: center; gap: 4px; height: 24px; padding: 0 8px; border-radius: 8px; background: var(--neutral); '
            f'color: var(--text); text-decoration: none; font-size: 12px; font-weight: 500; white-space: nowrap">{svg("doc", 12, 2)}{t}</a>')


def srcs(items):
    return f'<div style="display: flex; gap: 6px; flex-wrap: wrap; align-items: center"><span style="color: var(--text2); font-size: 12px">From</span>{"".join(src(s) for s in items)}</div>'


def num(v):
    return f'<span style="font-variant-numeric: tabular-nums">{v}</span>'


def table(cols, rows, right_from=1, bold_last=False, right=None):
    R = set(right) if right is not None else set(range(right_from, len(cols)))
    h = ''.join(th(c, right=i in R) for i, c in enumerate(cols))
    body = []
    for j, r in enumerate(rows):
        last = bold_last and j == len(rows) - 1
        cells = ''.join(td(num(v) if i in R else v, right=i in R, extra='font-weight: 600; ' if last else '') for i, v in enumerate(r))
        body.append(f'<tr style="border-top: 1px solid var(--line)">{cells}</tr>')
    return f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{h}</tr></thead><tbody>{"".join(body)}</tbody></table>'


# ---------------------------------------------------------------- charts (neutral bars; one series highlighted only when it means something)

def bars(vals, labels, aria, unit='', H=170, hi=None, fmt=None, every=1, maxv=None, W=1100):
    left, bottom = 8, 22
    n = len(vals)
    slot = (W - left) / n
    bw = max(6, slot * 0.62)
    m = maxv or max(v for v in vals if v is not None)
    out = []
    for i, v in enumerate(vals):
        x = left + i * slot + (slot - bw) / 2
        h = 0 if v is None else (v / m) * (H - bottom - 20)
        y = H - bottom - h
        fill = '#1b1b1b' if hi is None or i in hi else '#c6c6c6'
        if v is None:
            out.append(f'<rect x="{x:.1f}" y="{H - bottom - 2}" width="{bw:.1f}" height="2" fill="#c6c6c6"></rect>')
        else:
            out.append(f'<rect x="{x:.1f}" y="{y:.1f}" width="{bw:.1f}" height="{h:.1f}" rx="3" fill="{fill}"></rect>')
            if fmt:
                out.append(f'<text x="{x + bw / 2:.1f}" y="{y - 5:.1f}" text-anchor="middle" font-size="11" fill="#474747">{fmt(v)}</text>')
        if i % every == 0 or i == n - 1:
            out.append(f'<text x="{x + bw / 2:.1f}" y="{H - 6}" text-anchor="middle" font-size="11" fill="#474747">{labels[i]}</text>')
    return (f'<svg role="img" aria-label="{aria}" width="100%" viewBox="0 0 {W} {H}" style="display: block">'
            f'<line x1="0" x2="{W}" y1="{H - bottom}" y2="{H - bottom}" stroke="rgba(0,0,0,0.12)"></line>{"".join(out)}</svg>')


def hbar(label, pct, right, sub=''):
    s = f'<div style="color: var(--text2); font-size: 12px">{sub}</div>' if sub else ''
    return (f'<div style="display: flex; align-items: center; gap: 12px; padding: 6px 0"><div style="flex: 0 0 180px; min-width: 0"><div style="font-weight: 500">{label}</div>{s}</div>'
            f'<div role="img" aria-label="{label}: {right}" style="flex: 1 1 auto; height: 10px; border-radius: 9999px; background: #ececec"><div style="width: {pct}%; height: 10px; border-radius: 9999px; background: #1b1b1b"></div></div>'
            f'<div style="flex: 0 0 90px; text-align: right; font-variant-numeric: tabular-nums; font-weight: 500">{right}</div></div>')


def kpi(label, value, change, tone, base):
    b = badge(change, tone) if change else ''
    return (f'<div style="flex: 1 1 0; min-width: 0; padding: 16px 20px; border-radius: 12px; background: var(--card); border: 1px solid var(--line); display: flex; flex-direction: column; gap: 6px">'
            f'<div style="color: var(--text2); font-size: 12px; font-weight: 500">{label}</div>'
            f'<div style="display: flex; align-items: baseline; gap: 8px; flex-wrap: wrap"><span style="font-size: 24px; font-weight: 600; font-variant-numeric: tabular-nums; line-height: 1.15; white-space: nowrap">{value}</span>{b}</div>'
            f'<div style="color: var(--text2); font-size: 12px">{base}</div></div>')


def kpis(items):
    return f'<div style="display: flex; gap: 12px">{"".join(kpi(*k) for k in items)}</div>'


def range_bar(branch='Lalitpur', rng='This month · 1–24 Nov', compare='vs 1–24 Oct', export=True, open_=False):
    e = btn('Export to Excel', 'neutral', 36, 'download') if export else ''
    return (f'<div style="display: flex; gap: 8px; align-items: center; flex-wrap: wrap">{dd(branch)}{dd(rng, "clock")}'
            f'<span style="color: var(--text2); font-size: 12px">{compare}</span><span style="flex: 1 1 auto"></span>'
            f'<span style="color: var(--text2); font-size: 12px">Updated 8:15 am</span>{e}</div>')


# ---------------------------------------------------------------- Briefings

def brief_item(n, title, what, why, action, sources, state='open', tone='gray', who=''):
    tchip = {'gray': '', 'yellow': chip('Needs a look', 'yellow'), 'red': chip('Act this week', 'red'), 'green': chip('Going well', 'green')}[tone]
    if state == 'open':
        acts = f'<div style="display: flex; gap: 8px">{btn(f"Send task to {who}", "primary", 32, "send")}{btn("Edit", "neutral", 32)}{btn("Dismiss", "plain", 32)}</div>' if who else ''
    elif state == 'sent':
        acts = (f'<div style="display: flex; gap: 8px; align-items: center">{chip("Task sent to " + who + " · due Fri 27 Nov", "gray")}'
                f'<span style="color: var(--text2); font-size: 12px">by Dr. Anil Sharma, 8:31 am</span><a href="#" style="font-size: 12px">Undo</a></div>')
    elif state == 'ro':
        acts = f'<div style="color: var(--text2); font-size: 12px">Suggested task: {who}. Read-only access can\'t send tasks.</div>'
    else:
        acts = ''
    a = f'<div style="display: flex; flex-direction: column; gap: 4px"><div style="font-weight: 600">What to do</div><div>{action}</div></div>' if action else ''
    return (f'<article style="padding: 18px 20px; border-radius: 12px; background: var(--card); border: 1px solid var(--line); display: flex; flex-direction: column; gap: 10px">'
            f'<div style="display: flex; align-items: center; gap: 8px"><span style="color: var(--text2); font-size: 12px; font-variant-numeric: tabular-nums">{n}</span>{tchip}</div>'
            f'<h3 style="margin: 0; font-size: 17px; font-weight: 700; line-height: 1.35">{title}</h3><div>{what}</div>'
            f'<div style="display: flex; flex-direction: column; gap: 4px"><div style="font-weight: 600">Why</div><div>{why}</div></div>{a}{srcs(sources)}{acts}</article>')


ITEMS_ALL = [
    ('1 of 4', 'Baneshwor took 18% less last week',
     'NPR 372,100 from Sun 15 to Sat 21 Nov, against NPR 453,800 the week before. Lalitpur was up 2%, so the clinic as a whole was down 7%.',
     'Dr. Nabin Bista was on leave Wednesday and Thursday, and his 19 bookings were not moved to anyone else: 11 cancelled and 8 are not rebooked. '
     'That explains NPR 61,000 of the NPR 81,700 drop. The rest is fewer new patients (14, usually 20).',
     'Mina Gurung calls the 8 patients who are not rebooked this week. Next time a practitioner takes leave, move their bookings before the day.',
     ['19 bookings, 18–19 Nov', 'Leave: Dr. Nabin Bista', 'Payments, Baneshwor'], 'red', 'Mina Gurung'),
    ('2 of 4', 'Discounts at Lalitpur were three times the usual',
     '14 discounts worth NPR 38,600 last week. The usual is 4 or 5 a week, about NPR 12,000.',
     '9 of them are "Family 15%" on patients who are not linked to a family. All 9 were approved at the desk the same day. '
     'Nothing else changed: prices and the treatments booked look like a normal week.',
     'Suresh Bhandari checks the 9 family discounts and whether the rule was misunderstood.',
     ['14 discounts, 15–21 Nov', 'Discount rule: Family 15%'], 'yellow', 'Suresh Bhandari'),
    ('3 of 4', 'Four no-shows on Friday afternoon at Baneshwor',
     '4 of 9 patients did not come between 2 and 5 pm on Fri 20 Nov. The usual for that branch is about 1 in 15.',
     'All four were first visits booked online. The Follow-up agent sent each a confirmation the day before; none replied, and the '
     'front desk list of unconfirmed patients was not called that evening.',
     'The Baneshwor desk calls the unconfirmed list before 6 pm. It is already on their Home under Needs you.',
     ['4 bookings, Fri 20 Nov', 'Follow-up agent: 4 messages'], 'yellow', 'Mina Gurung'),
    ('4 of 4', 'Confirmations stay high at Lalitpur',
     '82% of patients confirmed before their visit last week (61% before the Follow-up agent). No-shows were 5.8%.',
     'Replies were handled without staff 91% of the time.', '',
     ['Follow-up agent scorecard'], 'green', ''),
]


def brief_head(branch='All branches', sub=None):
    s = sub or f'{NOW} · arrived 8:00 am · you opened it at 8:14 am on your phone'
    return (f'<div style="display: flex; flex-direction: column; gap: 6px"><div style="display: flex; gap: 8px; align-items: center">{ADV}<span style="color: var(--text2); font-size: 12px">{branch}</span></div>'
            f'<h2 style="margin: 0; font-size: 20px; font-weight: 600">Good morning. Last week in four points.</h2><div style="color: var(--text2)">{s}</div></div>')


def history(sel=0, items=None):
    items = items or [('Wed 25 Nov', '4 points · 1 sent as a task'), ('Tue 24 Nov', '3 points · 2 sent as tasks'), ('Mon 23 Nov', '2 points'), ('Sun 22 Nov', '3 points · 1 dismissed'),
                      ('Fri 20 Nov', '2 points · 2 sent as tasks'), ('Thu 19 Nov', '3 points')]
    rows = ''.join(f'<a href="#"{" aria-current=\"true\"" if i == sel else ""} style="display: flex; flex-direction: column; padding: 10px 12px; border-radius: 10px; text-decoration: none; color: var(--text); '
                   f'background: {"var(--neutral)" if i == sel else "transparent"}"><span style="font-weight: 600">{d}</span><span style="color: var(--text2); font-size: 12px">{s}</span></a>' for i, (d, s) in enumerate(items))
    return box('Earlier briefings', f'<div style="display: flex; flex-direction: column; gap: 2px; margin: 0 -8px">{rows}</div>', pad='16px 16px')


def settings_card(role=OW):
    who = 'You and Mina Gurung (Baneshwor) and Suresh Bhandari (Lalitpur) for their branch.' if role == OW else 'Dr. Anil Sharma (all branches) and you (Lalitpur).'
    body = (f'<div style="display: flex; flex-direction: column; gap: 8px"><div style="display: flex; justify-content: space-between"><span style="color: var(--text2)">Arrives</span><span>8:00 am, every day the clinic is open</span></div>'
            f'<div style="display: flex; justify-content: space-between"><span style="color: var(--text2)">Where</span><span>Here and a phone notification</span></div>'
            f'<div style="color: var(--text2); font-size: 12px">{who}</div></div>')
    return box('Briefing', body + (f'<a href="#" style="font-size: 12px">Change time or who gets it</a>' if role == OW else ''), pad='16px 16px')


def two(left, right, rw=320):
    return (f'<div style="display: grid; grid-template-columns: minmax(0, 1fr) {rw}px; gap: 24px; align-items: start">'
            f'<div style="display: flex; flex-direction: column; gap: 12px">{left}</div><div style="display: flex; flex-direction: column; gap: 12px">{right}</div></div>')


def b_owner(state0='open'):
    items = [brief_item(*i[:6], state=(state0 if k == 0 else 'open'), tone=i[6], who=i[7]) for k, i in enumerate(ITEMS_ALL)]
    inner = (head(T, 'Bright Smile · all branches', '') + tabs_bar('Briefings')
             + two(brief_head() + ''.join(items), history() + settings_card()))
    return inner


def br_owner():
    return rb(f'{T} · Briefings · Owner · All branches · P4 · new', OW, b_owner(), h=2000)


def br_task():
    body = (f'<div style="display: flex; gap: 8px; align-items: center">{chip("Owner\'s advisor drafted", "agent")}<span style="color: var(--text2); font-size: 12px">From today\'s briefing, point 1</span></div>'
            f'<label style="display: flex; flex-direction: column; gap: 6px"><span style="font-weight: 500">To</span>{dd("Mina Gurung · Manager, Baneshwor")}</label>'
            f'<label style="display: flex; flex-direction: column; gap: 6px"><span style="font-weight: 500">Task</span>'
            f'<div style="min-height: 96px; box-sizing: border-box; padding: 10px 12px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16); background: var(--card)">'
            f'Call the 8 patients whose bookings with Dr. Nabin Bista on 18–19 Nov were not moved, and offer them a time this week or next. The list is attached.</div></label>'
            f'<div style="display: flex; gap: 12px"><label style="flex: 1 1 0; display: flex; flex-direction: column; gap: 6px"><span style="font-weight: 500">Due</span>{dd("Fri 27 Nov")}</label>'
            f'<label style="flex: 1 1 0; display: flex; flex-direction: column; gap: 6px"><span style="font-weight: 500">Attached</span><span style="display: flex; gap: 6px; align-items: center; height: 36px">{src("8 patients")}</span></label></div>'
            f'<div style="color: var(--text2); font-size: 12px">Mina gets it on her Home under Needs you. The patients are not contacted until she calls.</div>')
    cover = zdialog('Edit the task for Mina Gurung', body, btn('Send task', 'primary') + btn('Cancel', 'neutral'), 560)
    return rb(f'{T} · Briefings · Owner · Edit the task (dialog) · P4 · new', OW, b_owner(), cover=cover, h=2000)


def br_sent():
    return rb(f'{T} · Briefings · Owner · Task sent · P4 · new', OW, b_owner('sent'), cover=toast('Task sent to Mina Gurung, due Fri 27 Nov.'), h=2000)


ITEMS_LAL = [ITEMS_ALL[1], ITEMS_ALL[3]]


def br_manager():
    items = [brief_item(*i[:6], tone=i[6], who=i[7]) for i in ITEMS_LAL]
    items[0] = items[0].replace('Send task to Suresh Bhandari', 'Add to my tasks')
    hd = (f'<div style="display: flex; flex-direction: column; gap: 6px"><div style="display: flex; gap: 8px; align-items: center">{ADV}<span style="color: var(--text2); font-size: 12px">Lalitpur</span></div>'
          f'<h2 style="margin: 0; font-size: 20px; font-weight: 600">Good morning. Last week at Lalitpur in two points.</h2><div style="color: var(--text2)">{NOW} · arrived 8:00 am</div></div>')
    inner = head(T, 'Lalitpur', '') + tabs_bar('Briefings') + two(hd + ''.join(items).replace('1 of 4', '1 of 2').replace('2 of 4', '1 of 2').replace('4 of 4', '2 of 2'),
                                                                   history(items=[('Wed 25 Nov', '2 points'), ('Tue 24 Nov', '2 points · 1 added to tasks'), ('Mon 23 Nov', '1 point'), ('Sun 22 Nov', '2 points')]) + settings_card(MG))
    return rb(f'{T} · Briefings · Manager · Lalitpur · P4 · new', MG, inner, h=1400)


def br_readonly():
    items = [brief_item(*i[:6], state='ro' if i[7] else 'open', tone=i[6], who=i[7]) for i in ITEMS_ALL[:2]]
    inner = head(T, 'Bright Smile · all branches · read-only', '') + tabs_bar('Briefings') + two(brief_head(sub=f'{NOW} · arrived 8:00 am') + ''.join(items), history())
    return rb(f'{T} · Briefings · Read-only · P4 · new', RO, inner, h=1400)


def br_empty():
    c = centre('clock', 'gray', 'Your first briefing comes once there are two weeks of bookings',
               'Bright Smile started on Mon 16 Nov. The Owner\'s advisor needs two full weeks to tell a normal week from an unusual one, so the first briefing arrives on Mon 30 Nov at 8:00 am. '
               'Clinic numbers and the reports work now.', btn('Open clinic numbers', 'neutral'))
    inner = head(T, 'Bright Smile · all branches', '') + tabs_bar('Briefings') + box('', c, pad='24px 20px')
    return rb(f'{T} · Briefings · Owner · New clinic (empty) · P4 · new', OW, inner, h=900)


def br_loading():
    one = box('', f'{sk("20%", 12)}{sk("60%", 20)}{sk("95%", 14)}{sk("80%", 14)}{sk("40%", 24, 8)}')
    inner = head(T, 'Bright Smile · all branches', '') + tabs_bar('Briefings') + two(f'<div aria-busy="true" style="display: flex; flex-direction: column; gap: 12px">{sk("45%", 22)}{one}{one}</div>', skel_rows(4))
    return rb(f'{T} · Briefings · Owner · Loading · P4 · new', OW, inner, h=900)


def br_error():
    inner = head(T, 'Bright Smile · all branches', '') + tabs_bar('Briefings') + error_box("Couldn't load briefings", 'Check the connection and try again. Clinic numbers and reports may still open.')
    return rb(f'{T} · Briefings · Owner · Error · P4 · new', OW, inner, h=900)


def br_paused():
    top = banner('Agents are paused.', 'The AI service is not responding, so today\'s briefing was not written. It will be sent as soon as the service is back. Clinic numbers and reports work as usual.', 'Details')
    c = centre('pause', 'gray', "Today's briefing is late", 'The Owner\'s advisor could not write it at 8:00 am. Yesterday\'s briefing is below the list on the right.', btn('Open clinic numbers', 'neutral'))
    inner = head(T, 'Bright Smile · all branches', '') + tabs_bar('Briefings') + two(box('', c, pad='24px 20px'), history(sel=1))
    return rb(f'{T} · Briefings · Owner · Agents paused · P4 · new', OW, inner, top=top, h=900)


# ---------------------------------------------------------------- Ask

def ask_box(value='', busy=False):
    v = f'<span>{value}</span>' if value else '<span style="color: #6a6a6a">Ask about bookings, money, patients, the team or the agents</span>'
    return (f'<div style="display: flex; gap: 8px; align-items: center; padding: 8px 8px 8px 14px; border-radius: 12px; background: var(--card); border: 1px solid rgba(0,0,0,0.16); box-shadow: 0 1px 2px rgba(0,0,0,0.04)">'
            f'<span style="color: var(--agent)">{svg("spark", 18, 1.8)}</span><label style="flex: 1 1 auto; min-width: 0">{v}</label>'
            f'{btn("Ask", "primary", 32, disabled=busy)}</div>')


def q_bubble(t, when='8:24 am'):
    return (f'<div style="align-self: flex-end; max-width: 70%; padding: 10px 14px; border-radius: 12px; background: var(--neutral)">{t}'
            f'<div style="color: var(--text2); font-size: 12px; margin-top: 2px">Dr. Anil Sharma · {when}</div></div>')


def answer(body, sources, follow=()):
    f = ''.join(btn(x, 'neutral', 28) for x in follow)
    return (f'<article style="padding: 18px 20px; border-radius: 12px; background: var(--card); border: 1px solid var(--line); display: flex; flex-direction: column; gap: 12px">'
            f'<div style="display: flex; gap: 8px; align-items: center">{ADV}<span style="color: var(--text2); font-size: 12px">8:24 am · numbers computed from the records, not estimated</span></div>'
            f'{body}{srcs(sources)}' + (f'<div style="display: flex; gap: 8px; flex-wrap: wrap">{f}</div>' if f else '') + '</article>')


ANS1 = ('<p style="margin: 0">Revenue at Baneshwor was <b>NPR 372,100</b> last week, down <b>NPR 81,700</b> (18%) on the week before. Three things explain it:</p>'
        '<ol style="margin: 0; padding-left: 20px; display: flex; flex-direction: column; gap: 6px">'
        '<li><b>Dr. Nabin Bista was on leave on 18 and 19 Nov.</b> His 19 bookings were not moved: 11 cancelled, 8 not rebooked. About NPR 61,000.</li>'
        '<li><b>Fewer new patients:</b> 14 against a usual 20. About NPR 14,000.</li>'
        '<li><b>Four no-shows on Friday afternoon</b>, all first visits. About NPR 6,700.</li></ol>'
        '<p style="margin: 0">Prices and discounts at Baneshwor were normal. I did not look at reasons patients gave for cancelling, because they are not recorded.</p>')


def ask_inner(conv, value='', busy=False):
    side = box('Try asking', ''.join(f'<a href="#" style="display: block; padding: 8px 0; border-top: 1px solid var(--line); text-decoration: none">{q}</a>' for q in
                                     ['Which treatments grew most this year?', 'How many patients haven\'t been back in 12 months?', 'Who gave the most discounts in November?',
                                      'What share of messages did agents handle last month?']), pad='16px 16px')
    side += note('<span style="color: var(--text2); font-size: 12px">Answers use only Bright Smile\'s records. The advisor reads; it never changes anything. Questions are kept for 30 days in your history.</span>')
    return head(T, 'Bright Smile · all branches', '') + tabs_bar('Ask') + two(f'<div style="display: flex; flex-direction: column; gap: 16px">{conv}</div>{ask_box(value, busy)}', side)


def ak_answer():
    conv = q_bubble('Why was revenue down last week at Baneshwor?') + answer(ANS1, ['19 bookings, 18–19 Nov', 'New patients, Baneshwor', '4 no-shows, Fri 20 Nov', 'Payments, 15–21 Nov'],
                                                                             ('Show the 8 patients not rebooked', 'Compare with Lalitpur', 'Make a task'))
    return rb(f'{T} · Ask · Owner · Answer with sources · P4 · new', OW, ask_inner(conv), h=1100)


def ak_unknown():
    body = ('<p style="margin: 0">I can\'t tell which patients will leave: the records don\'t show why people stop coming, and I don\'t make guesses about individual patients.</p>'
            '<p style="margin: 0">What the records do show: <b>212 patients</b> had a visit in 2025 and none since 1 Jan 2026. 64 of them had a treatment plan with steps still open.</p>')
    conv = q_bubble('Which patients are going to leave us?', '8:26 am') + answer(body, ['212 patients, last visit 2025', '64 open treatment plans'], ('Show the 64 with open plans', 'Ask the Follow-up agent about recalls'))
    return rb(f'{T} · Ask · Owner · Can\'t answer, says why · P4 · new', OW, ask_inner(conv), h=1000)


def ak_busy():
    think = (f'<article aria-busy="true" style="padding: 18px 20px; border-radius: 12px; background: var(--card); border: 1px solid var(--line); display: flex; flex-direction: column; gap: 10px">'
             f'<div style="display: flex; gap: 8px; align-items: center">{ADV}<span style="color: var(--text2); font-size: 12px">Reading bookings, leave and payments for 8–21 Nov</span></div>'
             f'{sk("90%", 14)}{sk("75%", 14)}{sk("82%", 14)}</article>')
    conv = q_bubble('Why was revenue down last week at Baneshwor?') + think
    return rb(f'{T} · Ask · Owner · Working on it · P4 · new', OW, ask_inner(conv, busy=True), h=900)


def ak_empty():
    c = centre('spark', 'gray', 'Ask a question about the clinic', 'Answers come from the clinic\'s own bookings, payments, patients, team and agents, with links to the records behind every number.')
    return rb(f'{T} · Ask · Owner · First open (empty) · P4 · new', OW, ask_inner(box('', c, pad='24px 20px')), h=900)


def ak_paused():
    top = banner_ai().replace('Confirmations and reply-to-confirm still send from fixed templates. Reminder drafts wait until it is back.', 'Ask is unavailable until it is back. Clinic numbers and reports work as usual.')
    c = centre('pause', 'gray', 'Ask is paused', 'The Owner\'s advisor can\'t answer while the AI service is down. Your earlier questions are still in your history.', btn('Open clinic numbers', 'neutral'))
    return rb(f'{T} · Ask · Owner · Agents paused · P4 · new', OW, ask_inner(box('', c, pad='24px 20px'), busy=True), top=top, h=900)


# ---------------------------------------------------------------- Clinic numbers

KPI_LAL = [('Revenue', 'NPR 2,155,300', '+6%', 'green', 'NPR 2,033,300 in 1–24 Oct'), ('Visits', '694', '+4%', 'green', '667 in 1–24 Oct'),
           ('New patients', '112', '−3%', 'gray', '115 in 1–24 Oct'), ('No-show rate', '5.8%', '−5.4 pts', 'green', '11.2% before the Follow-up agent'),
           ('Handled by agents', '64%', '+9 pts', 'green', 'of patient messages, no staff needed')]
KPI_ALL = [('Revenue', 'NPR 3,641,800', '+1%', 'gray', 'NPR 3,605,700 in 1–24 Oct'), ('Visits', '1,103', '−2%', 'gray', '1,125 in 1–24 Oct'),
           ('New patients', '181', '−8%', 'red', '197 in 1–24 Oct'), ('No-show rate', '6.7%', '−4.3 pts', 'green', '11.0% before the Follow-up agent'),
           ('Handled by agents', '61%', '+8 pts', 'green', 'of patient messages, no staff needed')]
REV_DAYS = [104, 108, 97, 101, 110, 90, 0, 98, 103, 96, 105, 107, 91, 0, 96, 104, 99, 108, 101, 104, 0, 111, 118, 104]
DAY_LBL = [str(i + 1) for i in range(24)]


def k(v):
    return f'{v}k' if v else ''


def rev_chart(branch='Lalitpur'):
    f = 1 if branch == 'Lalitpur' else 1.69
    vals = [None if v == 0 else round(v * f) for v in REV_DAYS]
    c = bars(vals, DAY_LBL, f'Revenue by day at {branch}, 1 to 24 November, in thousands of rupees. Saturdays closed.', fmt=k, every=1, H=190)
    return box('Revenue by day', c + '<div style="color: var(--text2); font-size: 12px">Thousands of rupees. Closed on Saturdays (7, 14 and 21 Nov).</div>', small('1–24 Nov'))


def chair_chart(all_=False):
    hrs = ['9 am', '10', '11', '12 pm', '1', '2', '3', '4', '5']
    vals = [52, 79, 88, 70, 38, 61, 84, 90, 57] if all_ else [58, 84, 91, 72, 41, 66, 88, 93, 62]
    where, chairs, avg = ('both branches', '7 chairs', '69%') if all_ else ('Lalitpur', '4 chairs', '73%')
    c = bars(vals, hrs, f'Chair use by hour at {where}, share of chair time booked: ' + ', '.join(f'{h} {v}%' for h, v in zip(hrs, vals)), fmt=lambda v: f'{v}%', maxv=100, H=200, W=540)
    return box('Chair use by hour', c + f'<div style="color: var(--text2); font-size: 12px">Share of chair time booked, {chairs}, open days in November. 1 pm is lunch for most of the team.</div>', small('Average ' + avg))


def dentist_chart(all_=False):
    extra = [('Dr. Nabin Bista', 63, '63%', 'Baneshwor · 2 days leave'), ('Dr. Anil Sharma', 72, '72%', 'Baneshwor · Owner')] if all_ else []
    rows = [('Dr. Ritu Joshi', 88, '88%', 'Orthodontics'), ('Kabita Lama', 81, '81%', 'Hygienist'), ('Dr. Bishal Karki', 69, '69%', 'Root canals · 2 days sick'),
            ('Dr. Pratik Shrestha', 54, '54%', 'Oral surgeon · Thursdays')] + extra
    if all_:
        rows = [(n, p, r, s if 'Baneshwor' in s else 'Lalitpur · ' + s) for n, p, r, s in rows]
    return box('Practitioner use', ''.join(hbar(n, p, r, s) for n, p, r, s in rows) + '<div style="color: var(--text2); font-size: 12px">Booked time as a share of each person\'s shifts.</div>', small('1–24 Nov'))


def numbers_inner(role=MG, branch='Lalitpur', kp=KPI_LAL, extra=''):
    sub = 'Lalitpur' if branch == 'Lalitpur' else 'Bright Smile · all branches'
    a = branch != 'Lalitpur'
    charts = f'<div style="display: grid; grid-template-columns: 1fr 1fr; gap: 12px">{chair_chart(a)}{dentist_chart(a)}</div>'
    return head(T, sub, '') + tabs_bar('Clinic numbers') + range_bar(branch) + kpis(kp) + extra + rev_chart(branch if branch == 'Lalitpur' else 'both branches') + charts


def nm_manager():
    return rb(f'{T} · Clinic numbers · Manager · Lalitpur · P3 · moves from Dashboard', MG, numbers_inner(), h=1300)


def cmp_table():
    rows = [('Lalitpur', 'NPR 2,155,300', '+6%', '694', '112', '5.8%', '64%'), ('Baneshwor', 'NPR 1,486,500', '−7%', '409', '69', '8.2%', '55%'),
            ('Both branches', 'NPR 3,641,800', '+1%', '1,103', '181', '6.7%', '61%')]
    return box('Branches side by side', table(['Branch', 'Revenue', 'vs October', 'Visits', 'New patients', 'No-show rate', 'Handled by agents'], rows, bold_last=True), small('1–24 Nov'))


def nm_owner():
    return rb(f'{T} · Clinic numbers · Owner · All branches · P3 · moves from Dashboard', OW, numbers_inner(OW, 'All branches', KPI_ALL, cmp_table()), h=1600)


def nm_range():
    opts = ['Today', 'Yesterday', 'This week', 'Last week', 'This month', 'Last month', 'This year', 'Custom range']
    lst = ''.join(f'<a href="#" role="menuitemradio" aria-checked="{"true" if o == "This month" else "false"}" style="display: flex; align-items: center; gap: 8px; height: 36px; padding: 0 10px; border-radius: 8px; text-decoration: none; '
                  f'background: {"var(--neutral)" if o == "This month" else "transparent"}"><span style="flex: 1 1 auto">{o}</span>{svg("check", 16, 2) if o == "This month" else ""}</a>' for o in opts)
    cmpx = (f'<div style="border-top: 1px solid var(--line); padding-top: 10px; display: flex; flex-direction: column; gap: 6px"><div style="font-weight: 500">Compare with</div>'
            f'<label style="display: flex; gap: 8px; align-items: center">{radio_(True)}Same days last month</label><label style="display: flex; gap: 8px; align-items: center">{radio_(False)}Same days last year</label>'
            f'<label style="display: flex; gap: 8px; align-items: center">{radio_(False)}No comparison</label></div>')
    menu = (f'<div role="menu" aria-label="Date range" style="position: absolute; top: 196px; left: 376px; width: 260px; box-sizing: border-box; padding: 8px; border-radius: 12px; background: var(--card); '
            f'border: 1px solid var(--line); box-shadow: 0 8px 24px rgba(0,0,0,0.14); display: flex; flex-direction: column; gap: 2px; z-index: 5">{lst}{cmpx}</div>')
    return rb(f'{T} · Clinic numbers · Manager · Choose dates (menu) · P3 · new', MG, numbers_inner(), cover=menu, h=1300)


def radio_(on):
    inner = '<span style="width: 8px; height: 8px; border-radius: 9999px; background: #1b1b1b"></span>' if on else ''
    return f'<span role="radio" aria-checked="{"true" if on else "false"}" style="width: 16px; height: 16px; border-radius: 9999px; border: 1.5px solid {"#1b1b1b" if on else "#919191"}; display: inline-flex; align-items: center; justify-content: center">{inner}</span>'


def nm_loading():
    one = ('<div style="flex: 1 1 0; padding: 16px 20px; border-radius: 12px; background: var(--card); border: 1px solid var(--line); display: flex; flex-direction: column; gap: 10px">'
           f'{sk("70%", 12)}{sk("50%", 28)}{sk("85%", 12)}</div>')
    inner = head(T, 'Lalitpur', '') + tabs_bar('Clinic numbers') + range_bar(export=False) + f'<div aria-busy="true" style="display: flex; gap: 12px">{one * 5}</div>' + skel_box(190) + \
        f'<div style="display: grid; grid-template-columns: 1fr 1fr; gap: 12px">{skel_box(170)}{skel_box(170)}</div>'
    return rb(f'{T} · Clinic numbers · Manager · Loading · P3 · new', MG, inner, h=1100)


def nm_error():
    inner = head(T, 'Lalitpur', '') + tabs_bar('Clinic numbers') + range_bar(export=False) + error_box("Couldn't load the numbers", 'Nothing is wrong with your data. Check the connection and try again.')
    return rb(f'{T} · Clinic numbers · Manager · Error · P3 · new', MG, inner, h=900)


def nm_empty():
    kp = [('Revenue', 'NPR 0', '', '', 'No payments yet'), ('Visits', '0', '', '', 'No visits yet'), ('New patients', '0', '', '', ''), ('No-show rate', '—', '', '', 'Shown after 20 visits'),
          ('Handled by agents', '—', '', '', 'No messages yet')]
    c = centre('reports', 'gray', 'Numbers appear after the first visits', 'Book and complete a few visits and take payments; these charts fill in by the next morning.', btn('Open the calendar', 'neutral'))
    inner = head(T, 'Bright Smile · all branches', '') + tabs_bar('Clinic numbers') + range_bar('All branches', export=False) + kpis(kp) + box('', c, pad='24px 20px')
    return rb(f'{T} · Clinic numbers · Owner · New clinic (empty) · P3 · new', OW, inner, h=900)


# ---------------------------------------------------------------- the report list

GROUPS = [
    ('Sales', [('Daily', "One day's bookings, revenue, payments and discounts, with the day's closing.", 'Opened yesterday'),
               ('Treatment revenue', 'Revenue by treatment and category.', 'Opened 3 days ago'),
               ('Discounts', 'Every discount, who gave it and who approved it.', 'Opened today'),
               ('Payments by method', 'Cash, Fonepay QR, card and bank transfer, with refunds.', '')]),
    ('Team', [('Performance', 'A score per practitioner, with the full breakdown.', 'Opened last week'),
              ('Attendance summary', 'Days worked, late, leave and absences per person.', '')]),
    ('Patients', [('New and returning', 'New patients, returning patients and how often they come back.', ''),
                  ('No-shows', 'No-shows by day, time, practitioner and how the booking was made.', ''),
                  ('Referral sources', 'Where new patients heard about the clinic, and what they spent.', '')]),
]


def rcard(t, d, when):
    w = f'<span style="color: var(--text2); font-size: 12px">{when}</span>' if when else ''
    return (f'<a href="#" style="display: flex; gap: 12px; align-items: flex-start; padding: 14px 16px; border-radius: 12px; background: var(--card); border: 1px solid var(--line); text-decoration: none; color: var(--text)">'
            f'<span style="flex: 0 0 32px; height: 32px; border-radius: 8px; background: var(--neutral); display: flex; align-items: center; justify-content: center">{svg("reports", 16, 1.8)}</span>'
            f'<span style="flex: 1 1 auto; min-width: 0; display: flex; flex-direction: column; gap: 2px"><span style="font-weight: 600">{t}</span><span style="color: var(--text2)">{d}</span>{w}</span>{svg("chev", 16, 2, "#6a6a6a")}</a>')


def list_inner(role=MG, sub='Lalitpur'):
    g = ''.join(f'<section style="display: flex; flex-direction: column; gap: 10px"><h2 style="margin: 0; font-size: 17px; font-weight: 700">{name}</h2>'
                f'<div style="display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 12px">{"".join(rcard(*r) for r in rows)}</div></section>' for name, rows in GROUPS)
    s = (f'<label style="display: flex; align-items: center; gap: 8px; width: 320px; height: 36px; box-sizing: border-box; padding: 0 12px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16); background: var(--card); color: #6a6a6a">'
         f'{svg("search", 16, 1.8)}<span>Find a report</span></label>')
    moved = note('<span style="color: var(--text2); font-size: 12px">Looking for Outstanding or Daily closing? They are in <a href="#">Money</a>. Attendance calendar and Transfers are in <a href="#">Team</a>.</span>')
    return head(T, sub, '') + tabs_bar('Reports') + s + g + moved


def rl_manager():
    return rb(f'{T} · Reports · Manager · List · P3 · changes', MG, list_inner(), h=1000)


def rl_readonly():
    return rb(f'{T} · Reports · Read-only · List · P3 · changes', RO, list_inner(RO, 'Bright Smile · all branches · read-only'), h=1000)


def report_page(name, group, sub, body, branch='Lalitpur', rng='Last week · 15–21 Nov', compare='vs 8–14 Nov', role=MG, cover='', h=1200, title_state='', ph='P3 · changes'):
    inner = crumb([f'<a href="#" style="color: var(--text2)">Reports</a>', group]) + head(name, sub, '') + range_bar(branch, rng, compare) + body
    return rb(f'{T} · {name} · {"Owner" if role == OW else "Manager"}{(" · " + title_state) if title_state else ""} · {ph}', role, inner, cover=cover, h=h)


def r_daily():
    k_ = kpis([('Revenue', 'NPR 104,200', '', '', '31 visits'), ('Collected', 'NPR 96,700', '', '', 'NPR 7,500 still due'), ('Discounts', 'NPR 3,100', '', '', '2 discounts'),
               ('Day closed', '6:42 pm', '', '', 'by Suresh Bhandari · cash matched')])
    pay = table(['Method', 'Payments', 'Amount'], [('Cash', '14', 'NPR 38,400'), ('Fonepay QR', '12', 'NPR 49,800'), ('Card', '2', 'NPR 6,000'), ('Bank transfer', '1', 'NPR 2,500'), ('Total', '29', 'NPR 96,700')], bold_last=True)
    tr = table(['Treatment', 'Visits', 'Revenue'], [('Scaling and polishing', '9', 'NPR 18,000'), ('Filling, composite', '7', 'NPR 24,500'), ('Root canal, molar', '2', 'NPR 30,000'),
                                                   ('Consultation', '8', 'NPR 4,000'), ('Braces review', '5', 'NPR 27,700')])
    body = k_ + f'<div style="display: grid; grid-template-columns: 1fr 1fr; gap: 12px">{box("Payments by method", pay)}{box("Treatments", tr)}</div>' + \
        note(f'<span style="font-size: 12px; color: var(--text2)">The closing itself is in <a href="#">Money › Daily closing</a>. This report reads it; it can\'t change it.</span>')
    return report_page('Daily', 'Sales', 'Lalitpur · Tue 24 Nov', body, rng='Tue 24 Nov', compare='', h=1000)


def r_treatment():
    rows = [('Orthodontics', 'Braces, aligners, reviews', '128', 'NPR 652,400', '+12%'), ('Root canals', 'Molar, premolar, front', '46', 'NPR 504,000', '+4%'),
            ('Fillings', 'Composite, GIC', '141', 'NPR 414,100', '−2%'), ('Hygiene', 'Scaling, polishing', '156', 'NPR 296,400', '+1%'),
            ('Extractions and surgery', 'Simple, wisdom tooth', '40', 'NPR 201,000', '+9%'), ('Consultations', '', '183', 'NPR 87,400', '0%'),
            ('All treatments', '', '694', 'NPR 2,155,300', '+5%')]
    tb_ = table(['Category', 'Includes', 'Visits', 'Revenue', 'vs October'], rows, right_from=2, bold_last=True)
    c = bars([652.4, 504.0, 414.1, 296.4, 201.0, 87.4], ['Orthodontics', 'Root canals', 'Fillings', 'Hygiene', 'Extractions', 'Consultations'], 'Revenue by category, thousands of rupees',
             fmt=lambda v: f'{v:.0f}k', H=180)
    body = box('Revenue by category', c) + box('', tb_ + '<a href="#" style="font-size: 12px">Show each treatment (38)</a>')
    return report_page('Treatment revenue', 'Sales', 'Lalitpur · revenue by treatment and category', body, rng='This month · 1–24 Nov', compare='vs 1–24 Oct', h=1100)


def r_discounts():
    return discounts_page()


def discounts_page(cover='', state=''):
    rows = [('Tue 17 Nov', 'Sujata Rai', 'Filling, composite', 'Family 15%', 'NPR 525', 'Front desk · Sarita Maharjan', 'Suresh Bhandari'),
            ('Tue 17 Nov', 'Bikash Thapa', 'Scaling and polishing', 'Family 15%', 'NPR 300', 'Front desk · Sarita Maharjan', 'Suresh Bhandari'),
            ('Wed 18 Nov', 'Manisha Shrestha', 'Root canal, molar', 'Senior citizen 10%', 'NPR 1,500', 'Front desk · Anita Karki', 'Suresh Bhandari'),
            ('Thu 19 Nov', 'Rajan K.C.', 'Braces review', 'Family 15%', 'NPR 825', 'Front desk · Sarita Maharjan', 'Suresh Bhandari'),
            ('Fri 20 Nov', 'Asha Gurung', 'Filling, composite', 'Staff family 50%', 'NPR 1,750', 'Dr. Ritu Joshi', 'Dr. Anil Sharma')]
    tb_ = table(['Date', 'Patient', 'Treatment', 'Discount', 'Amount', 'Asked by', 'Approved by'], rows, right=[4])
    k_ = kpis([('Discounts', '14', '+180%', 'red', '5 the week before'), ('Amount', 'NPR 38,600', '', '', 'NPR 12,100 the week before'), ('Share of revenue', '6.3%', '', '', 'usually about 2%'),
               ('Most used', 'Family 15%', '', '', '9 of 14')])
    body = k_ + box('Every discount', tb_ + '<div style="color: var(--text2); font-size: 12px">Showing 5 of 14 · <a href="#">Show all</a></div>', dd('Discount: all'))
    return report_page('Discounts', 'Sales', 'Lalitpur · who gave each discount and who approved it', body, h=1000, cover=cover, title_state=state)


def r_payments():
    rows = [('Cash', '61', 'NPR 182,400', '29%'), ('Fonepay QR', '78', 'NPR 341,900', '55%'), ('Card', '9', 'NPR 61,500', '10%'), ('Bank transfer', '4', 'NPR 38,000', '6%'),
            ('Refunds', '2', '−NPR 11,400', ''), ('Total collected', '150', 'NPR 612,400', '100%')]
    tb_ = table(['Method', 'Payments', 'Amount', 'Share'], rows, bold_last=True)
    body = (box('By method', ''.join(hbar(n, p, f'{p}%') for n, p in [('Fonepay QR', 55), ('Cash', 29), ('Card', 10), ('Bank transfer', 6)]))
            + box('', tb_ + '<div style="color: var(--text2); font-size: 12px">Refunds: 2, both approved by Suresh Bhandari with a reason. <a href="#">Show refunds</a></div>'))
    return report_page('Payments by method', 'Sales', 'Lalitpur · money collected, by how it was paid', body, h=1000, ph='P3 · new')


def r_performance():
    rows = [('1', 'Dr. Ritu Joshi', 'Orthodontics', '86', '142', 'NPR 812,400', '4.9%', '97%'), ('2', 'Kabita Lama', 'Hygienist', '81', '128', 'NPR 236,800', '5.1%', '99%'),
            ('3', 'Dr. Bishal Karki', 'Root canals', '74', '96', 'NPR 498,300', '6.3%', '91%'), ('4', 'Dr. Pratik Shrestha', 'Oral surgeon · Thursdays', '71', '31', 'NPR 186,400', '3.2%', '100%')]
    tb_ = table(['Rank', 'Practitioner', 'Focus', 'Score', 'Patients', 'Treatment value', 'No-shows', 'Notes signed'], rows, right_from=3)
    how = note('<span style="font-size: 12px; color: var(--text2)">Score out of 100: patients seen (30), treatment value (30), plans completed (20), no-shows (10), notes signed on time (10). '
               'Each practitioner sees only their own score, in My numbers.</span>')
    body = box('', tb_ + '<div style="color: var(--text2); font-size: 12px">Select a name for the full breakdown.</div>') + how
    return report_page('Performance', 'Team', 'Lalitpur · practitioners ranked by score', body, rng='This month · 1–24 Nov', compare='vs 1–24 Oct', h=900, ph='P3 · changes')


def r_attendance():
    rows = [('Dr. Ritu Joshi', '18', '18', '0', '0', '0', '100%'), ('Dr. Bishal Karki', '18', '16', '1', '2 sick', '0', '89%'), ('Kabita Lama', '18', '18', '3', '0', '0', '100%'),
            ('Suresh Bhandari', '19', '19', '0', '0', '0', '100%'), ('Anita Karki', '18', '17', '1', '1 annual', '0', '94%'), ('Sarita Maharjan', '18', '17', '0', '0', '1', '94%'),
            ('Ramesh Thapa', '18', '18', '2', '0', '0', '100%')]
    tb_ = table(['Person', 'Days due', 'Days worked', 'Late', 'Leave', 'Absent', 'Attendance'], rows)
    body = box('', tb_) + note('<span style="font-size: 12px; color: var(--text2)">Day-by-day detail and check-in times are in <a href="#">Team › Attendance</a>.</span>')
    return report_page('Attendance summary', 'Team', 'Lalitpur · per person', body, rng='This month · 1–24 Nov', compare='', h=900, ph='P3 · changes')


def r_newret():
    k_ = kpis([('New patients', '112', '−3%', 'gray', '115 in 1–24 Oct'), ('Returning patients', '418', '+6%', 'green', '394 in 1–24 Oct'),
               ('Came back within 6 months', '71%', '', '', 'of patients first seen in May'), ('Visits per patient', '1.3', '', '', 'this month')])
    c = bars([18, 24, 27, 22, 21], ['25 Oct', '1 Nov', '8 Nov', '15 Nov', '22 Nov (so far)'], 'New patients by week: 18, 24, 27, 22, 21', fmt=str, H=160)
    body = k_ + box('New patients by week', c)
    return report_page('New and returning', 'Patients', 'Lalitpur', body, rng='This month · 1–24 Nov', compare='vs 1–24 Oct', h=900, ph='P3 · new')


def r_noshow():
    k_ = kpis([('No-shows', '40', '', '', 'of 694 bookings'), ('No-show rate', '5.8%', '−5.4 pts', 'green', '11.2% before the Follow-up agent'),
               ('First visits', '9.6%', '', '', 'returning patients 4.4%'), ('Booked online', '8.1%', '', '', 'by phone or at the desk 4.9%')])
    by = [('Sunday', 4.1), ('Monday', 5.2), ('Tuesday', 5.0), ('Wednesday', 6.3), ('Thursday', 5.9), ('Friday', 8.4)]
    c = box('By day', ''.join(hbar(d, v * 8, f'{v}%') for d, v in by))
    t = box('By time', ''.join(hbar(d, v * 8, f'{v}%') for d, v in [('Before 11 am', 4.3), ('11 am – 2 pm', 5.1), ('2 – 5 pm', 7.9), ('After 5 pm', 6.0)]))
    body = k_ + f'<div style="display: grid; grid-template-columns: 1fr 1fr; gap: 12px">{c}{t}</div>'
    return report_page('No-shows', 'Patients', 'Lalitpur', body, rng='This month · 1–24 Nov', compare='vs before the agent (4 weeks to 24 Oct)', h=900, ph='P3 · new')


def r_referral():
    rows = [('Friend or family', '41', 'NPR 286,400', 'NPR 6,985'), ('Google search or Maps', '28', 'NPR 141,200', 'NPR 5,043'), ('Facebook', '19', 'NPR 64,900', 'NPR 3,416'),
            ('Referred by another doctor', '9', 'NPR 118,700', 'NPR 13,189'), ('Walked past', '7', 'NPR 21,000', 'NPR 3,000'), ('Not asked', '8', 'NPR 29,300', ''),
            ('All new patients', '112', 'NPR 661,500', 'NPR 5,906')]
    tb_ = table(['Source', 'New patients', 'Spent so far', 'Per patient'], rows, bold_last=True)
    body = box('', tb_) + note('<span style="font-size: 12px; color: var(--text2)">The source is asked on the new-patient form and in online booking. "Not asked" means the field was left empty.</span>')
    return report_page('Referral sources', 'Patients', 'Lalitpur · where new patients came from', body, rng='This month · 1–24 Nov', compare='', h=900, ph='P3 · changes')


def r_export():
    body = (f'<div style="display: flex; flex-direction: column; gap: 12px"><div style="display: flex; justify-content: space-between"><span style="color: var(--text2)">Report</span><span>Discounts · Lalitpur · 15–21 Nov</span></div>'
            f'<div style="display: flex; justify-content: space-between"><span style="color: var(--text2)">File</span><span>Excel (.xlsx), 14 rows</span></div>'
            f'<label style="display: flex; gap: 10px; align-items: center">{checkbox(True, "Include patient names")}<span>Include patient names</span></label>'
            f'<div style="color: var(--text2); font-size: 12px">Exports with patient names are recorded in the audit log with your name. Keep the file somewhere only staff can open.</div></div>')
    cover = zdialog('Export to Excel', body, btn('Download', 'primary', 36, 'download') + btn('Cancel', 'neutral'), 520)
    return discounts_page(cover, 'Export (dialog)')


def r_empty():
    c = centre('reports', 'gray', 'No discounts in these dates', 'Nothing was discounted at Lalitpur on Sun 22 Nov. Try a longer range.', btn('Last week', 'neutral') + btn('This month', 'neutral'))
    body = box('', c, pad='24px 20px')
    return report_page('Discounts', 'Sales', 'Lalitpur · who gave each discount and who approved it', body, rng='Sun 22 Nov', compare='', h=900, title_state='Nothing in range (empty)', ph='P3 · new')


def r_loading():
    body = skel_tiles() + skel_rows(6)
    return report_page('Discounts', 'Sales', 'Lalitpur · who gave each discount and who approved it', body, h=900, title_state='Loading', ph='P3 · new')


# ---------------------------------------------------------------- Agent reports

def ag_reports():
    share = bars([31, 33, 32, 47, 55, 58, 61, 64], ['4 Oct', '11 Oct', '18 Oct', '25 Oct', '1 Nov', '8 Nov', '15 Nov', '22 Nov'],
                 'Share of patient messages handled by agents with no staff, by week at Lalitpur: 31, 33, 32 before the Follow-up agent, then 47, 55, 58, 61, 64 percent',
                 fmt=lambda v: f'{v}%', maxv=100, hi={3, 4, 5, 6, 7}, H=180)
    legend = (f'<div style="display: flex; gap: 16px; font-size: 12px; color: var(--text2)"><span style="display: inline-flex; align-items: center; gap: 6px"><span style="width: 10px; height: 10px; border-radius: 2px; background: #c6c6c6"></span>Before the Follow-up agent (rules only)</span>'
              f'<span style="display: inline-flex; align-items: center; gap: 6px"><span style="width: 10px; height: 10px; border-radius: 2px; background: #1b1b1b"></span>With the Follow-up agent (on 25 Oct)</span></div>')
    rows = [(chip('Follow-up agent', 'agent'), 'Level 2 · Auto', '1,284', '82% confirmed', 'NPR 2.10', 'NPR 1,190')]
    h_ = th('Agent') + th('Autonomy') + th('Actions', True) + th('Outcome', True) + th('Cost per confirmed visit', True) + th('Cost this month', True)
    body_ = ''.join(f'<tr style="border-top: 1px solid var(--line)">{td(a)}{td(b, muted=True)}{td(num(c), True)}{td(d, True)}{td(num(e), True)}{td(num(f), True)}</tr>' for a, b, c, d, e, f in rows)
    sc = box('Scorecards', f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{h_}</tr></thead><tbody>{body_}</tbody></table>'
             f'<div style="color: var(--text2); font-size: 12px">Only agents that are live are listed. Cost is AI and SMS for the month so far.</div>', small('1–24 Nov'))
    k_ = kpis([('Handled by agents', '64%', '+32 pts', 'green', 'of patient messages last week; 32% before'), ('Staff time saved', '≈ 21 h', '', '', 'last week, at 1 minute per message'),
               ('Handed to a person', '9%', '', '', '20 of 223 replies last week'), ('Undone by staff', '3', '', '', 'of 1,284 actions this month')])
    inner = head(T, 'Lalitpur', '') + tabs_bar('Agents') + range_bar(rng='Last 8 weeks', compare='') + k_ + box('Handled by agents, by week', share + legend) + sc
    return rb(f'{T} · Agents · Manager · Lalitpur · P2 (basic), P4 · new', MG, inner, h=1200)


def ag_empty():
    c = centre('agents', 'gray', 'No agent is on yet', 'Agent reports start the day the first agent is turned on. Turn on the Follow-up agent in Agents.', btn('Open Agents', 'neutral'))
    inner = head(T, 'Lalitpur', '') + tabs_bar('Agents') + box('', c, pad='24px 20px')
    return rb(f'{T} · Agents · Manager · No agent on (empty) · P2 · new', MG, inner, h=900)


# ---------------------------------------------------------------- Practitioner: My numbers; front desk

def my_inner():
    k_ = kpis([('Patients seen', '142', '+8%', 'green', '131 in 1–24 Oct'), ('Treatment value', 'NPR 812,400', '+11%', 'green', 'what you treated; not your pay'),
               ('No-shows on your list', '4.9%', '', '', 'clinic 5.8%'), ('Notes signed the same day', '97%', '', '', '138 of 142'),
               ('Your score', '86', '', '', 'out of 100')])
    c = bars([31, 38, 41, 44, 19], ['25 Oct', '1 Nov', '8 Nov', '15 Nov', '22 Nov (so far)'], 'Your patients by week: 31, 38, 41, 44, 19', fmt=str, H=200, W=540)
    tr = table(['Treatment', 'Times', 'Value'], [('Braces review', '61', 'NPR 337,800'), ('Braces fitted', '6', 'NPR 270,000'), ('Aligner check', '22', 'NPR 66,000'),
                                                ('Consultation', '31', 'NPR 15,500'), ('Other', '48', 'NPR 123,100')])
    sc = box('Your score', ''.join(hbar(n, p, r) for n, p, r in [('Patients seen', 90, '27 of 30'), ('Treatment value', 93, '28 of 30'), ('Plans completed', 75, '15 of 20'),
                                                                  ('No-shows', 70, '7 of 10'), ('Notes signed on time', 90, '9 of 10')]))
    priv = note('<span style="font-size: 12px; color: var(--text2)">Only you, the managers and the owner see these numbers. Other practitioners\' numbers are not shown here. Your pay is in <a href="#">My work › Payslips</a>.</span>')
    rng = f'<div style="display: flex; gap: 8px; align-items: center">{dd("This month · 1–24 Nov", "clock")}<span style="color: var(--text2); font-size: 12px">vs 1–24 Oct</span></div>'
    return head('My numbers', 'Dr. Ritu Joshi · Lalitpur', '') + rng + k_ + f'<div style="display: grid; grid-template-columns: 1fr 1fr; gap: 12px">{box("Your patients by week", c)}{sc}</div>' + box('Your treatments', tr) + priv


def my_numbers():
    return rb(f'{T} · My numbers · Practitioner · P3 · new', PR, my_inner(), h=1300)


def fd_link():
    c = centre('lock', 'gray', 'Reports isn\'t part of front desk access', 'Ask Suresh Bhandari, your manager, if you need a number. Today\'s payments and closing are in Money.',
               btn('Open Money', 'neutral') + btn('Go to Home', 'plain'))
    inner = box('', c, pad='40px 20px')
    return board(f'{T} · Front desk opens a Reports link · P3 · new', FD, 6, page(inner), active='Home', h=900)


BOARDS = [
    ('RepBriefOwner', '', br_owner), ('RepBriefTask', '', br_task), ('RepBriefSent', '', br_sent), ('RepBriefManager', '', br_manager), ('RepBriefReadOnly', '', br_readonly),
    ('RepBriefEmpty', '', br_empty), ('RepBriefLoading', '', br_loading), ('RepBriefError', '', br_error), ('RepBriefPaused', '', br_paused),
    ('RepAskAnswer', '', ak_answer), ('RepAskUnknown', '', ak_unknown), ('RepAskBusy', '', ak_busy), ('RepAskEmpty', '', ak_empty), ('RepAskPaused', '', ak_paused),
    ('RepNumManager', '', nm_manager), ('RepNumOwnerAll', '', nm_owner), ('RepNumRange', '', nm_range), ('RepNumLoading', '', nm_loading), ('RepNumError', '', nm_error), ('RepNumEmpty', '', nm_empty),
    ('RepListManager', '', rl_manager), ('RepListReadOnly', '', rl_readonly), ('RepDaily', '', r_daily), ('RepTreatment', '', r_treatment), ('RepDiscounts', '', r_discounts),
    ('RepPayments', '', r_payments), ('RepExport', '', r_export), ('RepReportEmpty', '', r_empty), ('RepReportLoading', '', r_loading),
    ('RepPerformance', '', r_performance), ('RepAttendance', '', r_attendance), ('RepNewReturning', '', r_newret), ('RepNoShows', '', r_noshow), ('RepReferral', '', r_referral),
    ('RepAgents', '', ag_reports), ('RepAgentsEmpty', '', ag_empty), ('RepMine', '', my_numbers), ('RepFrontDeskLink', '', fd_link),
]

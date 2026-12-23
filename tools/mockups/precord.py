# Patient record (/:org/patients/:id): header with alerts, tabs, and a side column that stays the same on every tab.
# Today: header with prev/next (j/k), summary strip, overview (latest clinical summary, activity, details rail with DOB and
# notes, care team, treatments), visits with the full visit record, clinical notes with PDF, X-rays and photos with a viewer,
# billing. All kept. Added: medical alerts in the header (confirmed or not), a "Needs doing" list, the agent hand-off, the
# full timeline (messages, agents, forms, payments), treatment plans, forms and consents, family, consent per channel,
# P-number and old file number, branch per visit, and what the front desk may not see (Sadin, 2026-11-22).
from kit import *
from agents import (FD, PR, MG, OW, RO, page, box, side_card, kv2, centre, dialog, two_col, banner_ai)
from patients import (ICON, pb, fam, th, td, checkbox, toast, inp, seg2, small as _small, SUMAN)

ICON.update({'note': 'M6 3h9l4 4v14H6zM14 3v5h5M9 13h6M9 17h4', 'msg': 'M4 5h16v11H8l-4 4z', 'pay': 'M3 7h18v10H3zM3 11h18',
             'visit': 'M4 6h16v14H4zM4 11h16M8 3v5M16 3v5', 'form': 'M6 3h12v18H6zM9 8h6M9 12h6M9 16h3', 'xray': 'M4 5h16v14H4zM9 9v6M15 9v6M9 12h6',
             'compare': 'M12 3v18M4 6h6v12H4zM14 6h6v12h-6z', 'pdf': 'M6 3h9l4 4v14H6zM14 3v5h5', 'shield': 'M12 3l8 3v6c0 5-3.5 8-8 9-4.5-1-8-4-8-9V6z',
             'restore': 'M4 12a8 8 0 1 0 2.4-5.7M4 4v4h4'})

TABS_ALL = [('Overview', None), ('Timeline', None), ('Visits', '6'), ('Treatment plans', '1'), ('Documents and photos', '9'), ('Forms and consents', '5'), ('Money', None)]
CLINICAL = (PR, MG, OW, RO)   # who sees notes, X-rays and photos (read-only sees, cannot change)


def lock_line(text):
    return (f'<div style="display: flex; align-items: center; gap: 8px; color: var(--text2)">{svg("lock", 16, 1.8)}<span>{text}</span></div>')


def tabs_for(role):
    return [t for t in TABS_ALL if not (role == PR and t[0] == 'Money')]


def tabbar(role, sel):
    out = []
    for t, n in tabs_for(role):
        on = t == sel
        c = f'<span style="color: var(--text2); font-weight: 500; font-variant-numeric: tabular-nums">{n}</span>' if n else ''
        out.append(f'<a href="#" role="tab" aria-selected="{"true" if on else "false"}" style="flex: 0 0 auto; height: 40px; display: inline-flex; align-items: center; gap: 6px; text-decoration: none; white-space: nowrap; '
                   f'font-weight: {600 if on else 500}; color: {"var(--text)" if on else "var(--text2)"}; border-bottom: 2px solid {"#1b1b1b" if on else "transparent"}">{t}{c}</a>')
    return f'<nav role="tablist" aria-label="Patient record" style="display: flex; gap: 24px; border-bottom: 1px solid var(--line)">{"".join(out)}</nav>'


def alerts_row(role, confirmed_diabetes=False):
    unconf = (chip('Type 2 diabetes, on metformin', 'yellow') if confirmed_diabetes else
              f'<span style="display: inline-flex; align-items: center; gap: 6px">{chip("Not confirmed: diabetes")}'
              + ('<a href="#" style="font-size: 12px; font-weight: 600">Confirm</a>' if role == PR else '') + '</span>')
    add = '' if role == RO else '<a href="#" style="font-size: 12px; font-weight: 500; display: inline-flex; align-items: center; gap: 2px">+ Add alert</a>'
    return (f'<div style="display: flex; align-items: center; gap: 8px; flex-wrap: wrap"><span style="color: var(--text2); font-size: 12px; font-weight: 500">Medical alerts</span>'
            f'{chip("Allergy: penicillin", "red")}{chip("High BP · 150/95 on 12 Oct", "yellow")}{chip("Nervous about injections")}{unconf}{add}</div>')


def actions(role, archived=False):
    if role == RO:
        return ''
    if archived:
        return btn('Restore record', 'primary', 36, 'restore') + iconbtn('more', 'More actions', 36)
    collect = btn('Collect NPR 1,500', 'neutral') if role in (FD, MG, OW) else ''
    return collect + btn('Message', 'neutral', 36, 'msg') + btn('New booking', 'primary', 36, 'plus') + iconbtn('more', 'More actions', 36)


def header(role, archived=False, confirmed=False):
    pager = ('<div style="display: flex; align-items: center; gap: 4px; color: var(--text2); font-size: 12px"><span style="font-variant-numeric: tabular-nums">3 of 18 · Today</span>'
             f'{iconbtn("up", "Previous patient (K)", 28)}{iconbtn("down", "Next patient (J)", 28)}</div>')
    meta = ' · '.join(['P-01287', 'Old file 2079/412', '41', 'Male', '98510 23456', 'Nepali', 'Patient since Mar 2023', 'Lalitpur'])
    status = chip('Archived') if archived else chip('Today 12:15 pm', 'green')
    return (f'<header style="display: flex; flex-direction: column; gap: 12px">'
            f'<div style="display: flex; align-items: center"><nav aria-label="Breadcrumb" style="flex: 1 1 auto; font-size: 12px; color: var(--text2)"><a href="#" style="color: var(--text2)">Patients</a> / Suman Khadka</nav>{pager}</div>'
            f'<div style="display: flex; align-items: center; gap: 16px">{avatar("SK", 56)}<div style="flex: 1 1 auto; min-width: 0">'
            f'<div style="display: flex; align-items: center; gap: 10px"><h1 style="margin: 0; font-size: 24px; font-weight: 600; line-height: 1.25">Suman Khadka</h1>{status}{fam("Khadka family · 3")}</div>'
            f'<div style="color: var(--text2); white-space: nowrap; overflow: hidden; text-overflow: ellipsis">{meta}</div></div>'
            f'<div style="flex: 0 0 auto; display: flex; gap: 8px; align-items: center">{actions(role, archived)}</div></div>'
            f'{alerts_row(role, confirmed)}</header>')


# ---------------------------------------------------------------- side column (same on every tab)

def srow(k, v):
    return f'<div style="display: flex; gap: 12px; align-items: baseline"><span style="flex: 0 0 104px; color: var(--text2); font-size: 12px">{k}</span><span style="flex: 1 1 auto; min-width: 0">{v}</span></div>'


def side(role, paused=False, archived=False):
    contact = box('Contact and consent', (
        srow('Phone', '98510 23456 <span style="color: var(--text2); font-size: 12px">· WhatsApp</span>') + srow('Email', 'suman.khadka@gmail.com')
        + srow('Messages', 'WhatsApp, then SMS · in Nepali')
        + '<div style="height: 1px; background: var(--line)"></div>'
        + srow('Service', f'{chip("Allowed", "green")} <span style="color: var(--text2); font-size: 12px">from his booking, 12 Mar 2023</span>')
        + srow('Offers and news', f'{chip("Not given")}')
        + srow('Recording', '<span>Asked at each visit · agreed 3 Nov</span>')), gap=10)
    family = box('Family', (
        '<div style="display: flex; flex-direction: column; gap: 8px">'
        + ''.join(f'<div style="display: flex; align-items: center; gap: 10px">{avatar(i, 28)}<a href="#" style="flex: 1 1 auto; text-decoration: none; font-weight: 500">{n}</a><span style="color: var(--text2); font-size: 12px">{r}</span></div>'
                  for i, n, r in (('SK', 'Sita Khadka', 'Wife · 38'), ('AK', 'Aarav Khadka', 'Son · 9')))
        + '</div>' + _small('Suman’s phone is the family contact.')), right=('' if role == RO else '<a href="#" style="font-size: 12px; font-weight: 500">Edit</a>'), gap=10)
    details = box('Details', (
        srow('Date of birth', '14 Jan 1985 <span style="color: var(--text2); font-size: 12px">· 30 Poush 2041 BS</span>') + srow('Address', 'Jawalakhel, Lalitpur')
        + srow('Emergency', 'Sita Khadka · 98412 60033') + srow('Home branch', 'Lalitpur') + srow('Found us', 'Friend or family')
        + srow('Staff note', 'Prefers late-morning slots. Pays by Fonepay.')), right=('' if role == RO else '<a href="#" style="font-size: 12px; font-weight: 500">Edit</a>'), gap=10)
    if archived:
        acts = '<div style="color: var(--text2)">Agents do not message archived patients. Nothing has been sent since 21 Nov.</div>'
    elif paused:
        acts = (f'<div style="color: var(--text2)">Agents are paused. Nothing has been sent to Suman since 10:05 am; the reminder for his review waits.</div>')
    else:
        acts = ''.join(
            f'<div style="display: flex; gap: 10px"><span style="flex: 0 0 24px; height: 24px; border-radius: 9999px; background: var(--agent-muted); color: var(--on-agent-muted); display: flex; align-items: center; justify-content: center">{svg("spark", 12, 2)}</span>'
            f'<div style="flex: 1 1 auto; min-width: 0"><div>{t}</div><div style="color: var(--text2); font-size: 12px">{w}</div></div>{u}</div>'
            for t, w, u in (('Handed off his question about eating before the extraction', 'Follow-up agent · today 9:41 am', ''),
                            ('Confirmed today’s booking from his “YES” reply', 'Follow-up agent · yesterday 9:15 am', '<a href="#" style="font-size: 12px; font-weight: 500">Undo</a>'),
                            ('Sent the day-before reminder on WhatsApp', 'Follow-up agent · approved by Anita Karki · yesterday 9:02 am', '')))
    agent = box('Agent activity', f'<div style="display: flex; flex-direction: column; gap: 12px">{acts}</div>', right='<a href="#" style="font-size: 12px; font-weight: 500">All</a>', gap=12)
    return agent + contact + family + details


# ---------------------------------------------------------------- overview

def need_row(icon, title, sub, act, agent=False):
    ic = (f'<span style="flex: 0 0 32px; height: 32px; border-radius: 9999px; background: {"var(--agent-muted)" if agent else "var(--neutral)"}; color: {"var(--on-agent-muted)" if agent else "var(--text)"}; '
          f'display: flex; align-items: center; justify-content: center">{svg(icon, 16, 1.8)}</span>')
    return (f'<div style="display: flex; gap: 12px; align-items: center; padding: 12px 0; border-top: 1px solid var(--line)">{ic}<div style="flex: 1 1 auto; min-width: 0">'
            f'<div style="font-weight: 600">{title}</div><div style="color: var(--text2)">{sub}</div></div><div style="flex: 0 0 auto; display: flex; gap: 8px">{act}</div></div>')


def handoff(role):
    who = chip('Follow-up agent handed off', 'agent')
    text = ('“Suman asked on WhatsApp if he can eat before today’s extraction. That is a clinical question, so I did not answer. '
            'I told him the clinic will reply before 11:30 am.”')
    act = btn('Take over', 'primary', 32) if role == PR else ('<span style="color: var(--text2); font-size: 12px">With Dr. Ritu Joshi</span>' if role == FD else btn('Open in Inbox', 'neutral', 32))
    return (f'<div style="display: flex; flex-direction: column; gap: 8px; padding: 12px 0; border-top: 1px solid var(--line)"><div style="display: flex; align-items: center; gap: 8px">{who}'
            f'<span style="color: var(--text2); font-size: 12px">WhatsApp · today 9:41 am · clinical</span><span style="margin-left: auto">{act}</span></div><div>{text}</div></div>')


def needs(role):
    rows = handoff(role)
    if role == PR:
        rows += need_row('alert', 'Confirm an alert: diabetes', 'Suman wrote it on his intake form on 20 Nov. Check before today’s extraction.', btn('Confirm', 'neutral', 32))
        rows += need_row('form', 'Extraction consent not signed', 'Front desk will get it signed when he arrives.', '<span style="color: var(--text2); font-size: 12px">Front desk</span>')
    elif role == RO:
        rows += need_row('form', 'Extraction consent not signed', 'Needed before today’s 12:15 pm visit.', '')
    else:
        rows += need_row('form', 'Extraction consent not signed', 'Needed before today’s 12:15 pm visit.', btn('Sign at the desk', 'neutral', 32, 'tablet') + btn('Send link', 'plain', 32))
        rows += need_row('pay', 'NPR 1,500 due', 'From the X-ray and check-up on 3 Nov. Paid NPR 2,000 of NPR 3,500.', btn('Collect', 'neutral', 32))
    return box('Needs doing', f'<div style="margin-bottom: -12px">{rows}</div>', right=chip('3', 'yellow'))


def upnext(role):
    return box('Coming up', (
        f'<div style="display: flex; gap: 16px; align-items: flex-start"><div style="flex: 0 0 96px"><div style="font-weight: 600">Today</div><div style="color: var(--text2); font-variant-numeric: tabular-nums">12:15 pm</div></div>'
        f'<div style="flex: 1 1 auto"><div style="font-weight: 600">Extraction, upper right wisdom tooth (18)</div><div style="color: var(--text2)">Dr. Ritu Joshi · Chair 2 · Lalitpur · NPR 8,000</div>'
        f'<div style="display: flex; gap: 6px; margin-top: 6px; flex-wrap: wrap">{chip("Confirmed", "green")}{chip("Follow-up agent", "agent")}<span style="color: var(--text2); font-size: 12px">confirmed by his WhatsApp reply</span></div></div>'
        f'<a href="#" style="font-weight: 500">Open booking</a></div>'
        f'<div style="display: flex; gap: 16px; align-items: center; padding-top: 12px; border-top: 1px solid var(--line)"><div style="flex: 0 0 96px; color: var(--text2)">In the plan</div>'
        f'<div style="flex: 1 1 auto">Filling, lower left (36) <span style="color: var(--text2)">· not booked · NPR 4,500</span></div>'
        + ('' if role == RO else btn('Book', 'neutral', 32)) + '</div>'))


def latest_note(role):
    if role not in CLINICAL:
        return box('Latest clinical note', lock_line('Clinical note by Dr. Ritu Joshi · 3 Nov. Only practitioners and managers see clinical notes.'))
    rows = ''.join(f'<div style="display: grid; grid-template-columns: 104px minmax(0, 1fr); gap: 12px"><span style="color: var(--text2)">{k}</span><span>{v}</span></div>'
                   for k, v in (('Complaint', 'On-and-off pain, upper right back, 2 weeks.'), ('Findings', 'Partly erupted 18, pericoronitis. 36 and 46: early occlusal decay.'),
                                ('Assessment', 'Pericoronitis of 18. Caries 36, 46.'), ('Plan', 'Extract 18 if symptoms persist. Fill 36 and 46. Scaling every 6 months.')))
    who = f'<div style="display: flex; gap: 6px; align-items: center; flex-wrap: wrap">{chip("Scribe drafted", "agent")}{chip("Reviewed by Dr. Ritu Joshi")}<span style="color: var(--text2); font-size: 12px">signed 3 Nov, 4:12 pm</span></div>'
    return box('Latest clinical note', who + f'<div style="display: flex; flex-direction: column; gap: 8px">{rows}</div>'
               + f'<div style="display: flex; gap: 8px">{btn("Open visit", "neutral", 32)}{btn("Download PDF", "plain", 32, "pdf")}</div>',
               right='<span style="color: var(--text2); font-size: 12px">X-ray and check-up · 3 Nov</span>')


def plan_summary(role):
    bar = ('<div role="progressbar" aria-valuenow="25" aria-valuemin="0" aria-valuemax="100" aria-label="Plan progress" style="height: 8px; border-radius: 9999px; background: #e2e2e2; overflow: hidden">'
           '<div style="width: 25%; height: 100%; background: #1b1b1b"></div></div>')
    return box('Treatment plan', (
        f'<div style="display: flex; align-items: center; gap: 8px"><span style="font-weight: 600; flex: 1 1 auto">Wisdom tooth and fillings</span>{chip("Accepted 3 Nov", "green")}</div>'
        f'{bar}<div style="display: flex; color: var(--text2)"><span style="flex: 1 1 auto">1 of 4 done · extraction today</span>'
        + ('<span>NPR 3,500 of NPR 20,500 paid</span>' if role != PR else '<span>Next: filling 36</span>') + '</div>'), right='<a href="#" style="font-size: 12px; font-weight: 500">Open plan</a>')


def recent(role, archived=False):
    items = [('msg', 'Asked about eating before the extraction', 'WhatsApp · Suman · today 9:40 am', ''),
             ('check', 'Booking confirmed', 'Follow-up agent · from his “YES” · yesterday 9:15 am', 'agent'),
             ('form', 'Medical history form filled', 'By Suman, from a link · 20 Nov', ''),
             ('note', 'Clinical note signed' if role in CLINICAL else 'Clinical note signed by Dr. Ritu Joshi', 'Scribe drafted, reviewed by Dr. Ritu Joshi · 3 Nov' if role in CLINICAL else '3 Nov · content hidden', '')]
    if archived:
        items = [('archive', 'Record archived: moved away', 'Suresh Bhandari · 21 Nov', '')] + items[2:]
    rows = ''.join(f'<div style="display: flex; gap: 12px; align-items: center"><span style="flex: 0 0 28px; height: 28px; border-radius: 9999px; background: {"var(--agent-muted)" if a else "var(--neutral)"}; color: {"var(--on-agent-muted)" if a else "var(--text)"}; display: flex; align-items: center; justify-content: center">{svg("spark" if a else i, 14, 2)}</span>'
                   f'<div style="flex: 1 1 auto"><div>{t}</div><div style="color: var(--text2); font-size: 12px">{s}</div></div></div>' for i, t, s, a in items)
    return box('Recent', f'<div style="display: flex; flex-direction: column; gap: 12px">{rows}</div>', right='<a href="#" style="font-size: 12px; font-weight: 500">Full timeline</a>')


def overview(role, paused=False, archived=False):
    if archived:
        return latest_note(role) + plan_summary(role) + recent(role, True)
    return needs(role) + upnext(role) + latest_note(role) + plan_summary(role) + recent(role)


# ---------------------------------------------------------------- timeline

def tl_item(icon, title, who, time, detail='', link='', agent=False, locked=False):
    ic = (f'<span style="flex: 0 0 32px; height: 32px; border-radius: 9999px; background: {"var(--agent-muted)" if agent else "var(--card)"}; border: {"0" if agent else "1px solid var(--line)"}; '
          f'color: {"var(--on-agent-muted)" if agent else "var(--text)"}; display: flex; align-items: center; justify-content: center; position: relative; z-index: 1">{svg("spark" if agent else icon, 15, 1.8)}</span>')
    d = f'<div style="margin-top: 6px; padding: 10px 12px; border-radius: 10px; background: var(--body)">{detail}</div>' if detail else ''
    if locked:
        d = f'<div style="margin-top: 6px">{lock_line("Content hidden. Only practitioners and managers see clinical notes.")}</div>'
    l = f'<a href="#" style="flex: 0 0 auto; font-size: 12px; font-weight: 500">{link}</a>' if link else ''
    return (f'<div style="display: flex; gap: 12px; position: relative">{ic}<div style="flex: 1 1 auto; min-width: 0; padding-bottom: 18px">'
            f'<div style="display: flex; align-items: baseline; gap: 8px"><span style="font-weight: 600; flex: 1 1 auto">{title}</span>{l}<span style="flex: 0 0 auto; color: var(--text2); font-size: 12px; font-variant-numeric: tabular-nums">{time}</span></div>'
            f'<div style="display: flex; gap: 6px; flex-wrap: wrap; align-items: center; margin-top: 2px">{who}</div>{d}</div></div>')


def tday(label):
    return f'<div style="font-size: 12px; font-weight: 600; color: var(--text2); padding: 4px 0 10px 44px">{label}</div>'


def timeline(role):
    clin = role in CLINICAL
    filt = ''.join(f'<button type="button" aria-pressed="{"true" if f == "All" else "false"}" style="height: 28px; padding: 0 10px; border-radius: 10px; border: 0; font-size: 12px; font-weight: 500; '
                   f'background: {"var(--neutral)" if f == "All" else "transparent"}; color: {"var(--text)" if f == "All" else "var(--text2)"}">{f}</button>'
                   for f in ('All', 'Visits', 'Notes', 'Messages', 'Payments', 'Forms', 'Agents'))
    bar = (f'<div style="display: flex; align-items: center; gap: 4px">{filt}<span style="flex: 1 1 auto"></span>'
           f'<label style="flex: 0 0 240px; display: flex; align-items: center; gap: 8px; height: 32px; box-sizing: border-box; padding: 0 10px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16); color: #6a6a6a; font-size: 12px">{svg("search", 14, 1.8)}Search this patient’s history</label></div>')
    g = chip
    items = (
        tday('Today · Tue 24 Nov')
        + tl_item('msg', 'Follow-up agent handed off a clinical question', g('Follow-up agent', 'agent') + _small('to Dr. Ritu Joshi'), '9:41 am',
                  '“Suman asked if he can eat before the extraction. That is clinical, so I did not answer. I told him the clinic will reply before 11:30 am.”', 'Open in Inbox', agent=True)
        + tl_item('msg', 'Message from Suman', g('WhatsApp') + _small('Nepali'), '9:40 am',
                  '<span style="font-family: \'Noto Sans Devanagari\', sans-serif; line-height: 1.6">आज दाँत निकाल्नु अघि खाना खान मिल्छ?</span> <span style="color: var(--text2)">(Can I eat before the extraction today?)</span>')
        + tday('Yesterday · Mon 23 Nov')
        + tl_item('check', 'Booking confirmed', g('Follow-up agent', 'agent') + _small('from his reply “YES”'), '9:15 am', '', 'Undo', agent=True)
        + tl_item('msg', 'Reminder sent', g('Follow-up agent drafted', 'agent') + g('Approved by Anita Karki') + g('Read', 'green'), '9:02 am',
                  'Namaste Suman, a reminder: your extraction with Dr. Ritu Joshi is tomorrow, Tue 24 Nov, at 12:15 pm at Bright Smile Lalitpur. Reply YES to confirm or CHANGE to move it.', agent=True)
        + tday('Fri 20 Nov')
        + tl_item('form', 'Medical history form filled', g('By Suman') + _small('from a link on WhatsApp'), '7:42 pm', 'New on this form: diabetes, on metformin. Added as an alert, not confirmed.', 'View form')
        + tl_item('visit', 'Booked: extraction, Tue 24 Nov, 12:15 pm', g('Booked by Anita Karki') + _small('Lalitpur · Dr. Ritu Joshi'), '11:05 am')
        + tday('Tue 3 Nov')
        + tl_item('note', 'Clinical note signed', (g('Scribe drafted', 'agent') + g('Reviewed by Dr. Ritu Joshi')) if clin else g('Dr. Ritu Joshi'), '4:12 pm',
                  'Pericoronitis of 18. Caries 36, 46. Plan: extract 18 if symptoms persist; fill 36 and 46.' if clin else '', 'Open visit' if clin else '', locked=not clin)
        + tl_item('pay', 'Paid NPR 2,000 of NPR 3,500', g('Collected by Anita Karki') + _small('Fonepay'), '4:20 pm', '', 'Receipt')
        + tl_item('xray', '2 X-rays added' if clin else 'X-rays added', g('Dr. Ritu Joshi'), '3:48 pm', '', 'View' if clin else '', locked=False)
        + tl_item('visit', 'Visit: X-ray and check-up', g('Completed', 'green') + _small('Dr. Ritu Joshi · Chair 2 · Lalitpur'), '3:30 pm')
        + tday('Mon 12 Oct')
        + tl_item('alert', 'Alert added and confirmed: high BP, 150/95', g('Dr. Bishal Karki') + _small('Baneshwor'), '10:40 am')
    )
    line = '<div style="position: absolute; left: 15px; top: 40px; bottom: 20px; width: 2px; background: var(--line)"></div>'
    return box('', bar + f'<div style="position: relative">{line}{items}</div>'
               + f'<div style="text-align: center">{btn("Show earlier: 14 more since March 2023", "neutral", 32)}</div>', pad='16px 20px', gap=16)


# ---------------------------------------------------------------- visits

def visits(role):
    clin = role in CLINICAL
    rows = [('Today', '12:15 pm', 'Extraction, wisdom tooth (18)', 'Dr. Ritu Joshi', 'Lalitpur', chip('Confirmed', 'green'), 'NPR 8,000 · at the visit'),
            ('3 Nov', '3:30 pm', 'X-ray and check-up', 'Dr. Ritu Joshi', 'Lalitpur', chip('Completed', 'green'), chip('NPR 1,500 due', 'yellow')),
            ('12 Oct', '10:15 am', 'Scaling and polishing', 'Kabita Lama', 'Baneshwor', chip('Completed', 'green'), 'Paid'),
            ('2 Feb', '11:00 am', 'Filling, upper left (26)', 'Dr. Ritu Joshi', 'Lalitpur', chip('Completed', 'green'), 'Paid'),
            ('18 Dec 2025', '4:00 pm', 'Check-up', 'Dr. Ritu Joshi', 'Lalitpur', chip('No show', 'red'), '—'),
            ('12 Mar 2025', '9:30 am', 'Check-up and cleaning', 'Dr. Anil Sharma', 'Lalitpur', chip('Completed', 'green'), 'Paid')]
    body = ''
    for i, (d, t, tr, p, b, st, m) in enumerate(rows):
        open_ = i == 1
        body += (f'<tr style="border-top: 1px solid var(--line){"; background: var(--neutral)" if open_ else ""}">{td(f"<span style=\"font-weight: 600\">{d}</span><div style=\"color: var(--text2); font-size: 12px\">{t}</div>")}'
                 f'{td(tr)}{td(p, muted=True)}{td(b, muted=True)}{td(st)}{td(m, muted=True)}<td style="padding: 10px 12px; text-align: right">{iconbtn("up" if open_ else "down", "Show visit", 28)}</td></tr>')
        if open_:
            if clin:
                inner = (f'<div style="display: flex; gap: 6px; align-items: center">{chip("Scribe drafted", "agent")}{chip("Reviewed by Dr. Ritu Joshi")}<span style="color: var(--text2); font-size: 12px">signed 3 Nov, 4:12 pm</span></div>'
                         + ''.join(f'<div style="display: grid; grid-template-columns: 120px minmax(0, 1fr); gap: 12px"><span style="color: var(--text2)">{k}</span><span>{v}</span></div>'
                                   for k, v in (('Complaint', 'On-and-off pain, upper right back, 2 weeks. Worse when chewing.'), ('Findings', 'Partly erupted 18, mesioangular, gum swollen over it. 36 and 46: early occlusal decay. BP 138/88 today.'),
                                                ('X-rays', 'OPG and periapical of 18.'), ('Assessment', 'Pericoronitis of 18. Caries 36, 46.'), ('Plan', 'Extract 18 if symptoms persist. Fill 36 and 46. Scaling every 6 months.'),
                                                ('Doctor’s note', 'Nervous about injections; explain each step.')))
                         + f'<div style="display: flex; gap: 8px">{"".join(f"<div role=\"img\" aria-label=\"{a}\" style=\"width: 120px; height: 84px; border-radius: 8px; background: #2b2b2b\"></div>" for a in ("OPG X-ray, 3 Nov", "Periapical X-ray of 18, 3 Nov"))}</div>'
                         + f'<div style="display: flex; gap: 8px">{btn("Download PDF", "neutral", 32, "pdf")}{btn("Open in calendar", "plain", 32)}</div>')
            else:
                inner = lock_line('Clinical note by Dr. Ritu Joshi. Only practitioners and managers see clinical notes.') + f'<div>{btn("Open in calendar", "neutral", 32)}</div>'
            body += f'<tr style="background: var(--neutral)"><td colspan="7" style="padding: 4px 16px 16px"><div style="padding: 16px; border-radius: 10px; background: var(--card); display: flex; flex-direction: column; gap: 10px">{inner}</div></td></tr>'
    tbl = f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{th("Date")}{th("Treatment")}{th("Practitioner")}{th("Branch")}{th("Status")}{th("Money")}{th("")}</tr></thead><tbody>{body}</tbody></table>'
    return box('', f'<div style="padding: 0 12px; display: flex; gap: 8px; align-items: center"><span style="color: var(--text2); flex: 1 1 auto">6 visits since March 2023 · 5 completed · 1 no-show</span>{btn("Download all notes", "neutral", 32, "pdf") if clin else ""}</div>' + tbl, pad='16px 8px 8px', gap=10)


# ---------------------------------------------------------------- treatment plans

def plans(role):
    money = role != PR
    items = [('X-ray and check-up', '—', chip('Done 3 Nov', 'green'), 'NPR 3,500', ''),
             ('Extraction, wisdom tooth', '18', chip('Booked today', 'green'), 'NPR 8,000', ''),
             ('Filling, composite', '36', chip('Not booked', 'yellow'), 'NPR 4,500', btn('Book', 'neutral', 28)),
             ('Filling, composite', '46', chip('Not booked', 'yellow'), 'NPR 4,500', btn('Book', 'neutral', 28))]
    body = ''.join(f'<tr style="border-top: 1px solid var(--line)">{td(str(i + 1), muted=True)}{td(n)}{td(t, muted=True)}{td(s)}' + (td(p, right=True) if money else '') + f'<td style="padding: 8px 12px; text-align: right">{a if role != RO else ""}</td></tr>'
                   for i, (n, t, s, p, a) in enumerate(items))
    tot = (f'<tr style="border-top: 1px solid var(--line)"><td></td><td style="padding: 10px 12px; font-weight: 600">Total</td><td></td><td style="padding: 10px 12px; color: var(--text2)">1 of 4 done</td>'
           + (f'<td style="padding: 10px 12px; text-align: right; font-weight: 600; font-variant-numeric: tabular-nums">NPR 20,500</td>' if money else '') + '<td></td></tr>')
    tbl = f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{th("")}{th("Treatment")}{th("Tooth")}{th("State")}{th("Price", right=True) if money else ""}{th("")}</tr></thead><tbody>{body}{tot}</tbody></table>'
    bar = ('<div role="progressbar" aria-valuenow="25" aria-valuemin="0" aria-valuemax="100" aria-label="Plan progress" style="height: 8px; border-radius: 9999px; background: #e2e2e2; overflow: hidden">'
           '<div style="width: 25%; height: 100%; background: #1b1b1b"></div></div>')
    p1 = box('Wisdom tooth and fillings', (
        f'<div style="display: flex; gap: 6px; align-items: center; flex-wrap: wrap">{chip("Accepted", "green")}<span style="color: var(--text2)">Proposed by Dr. Ritu Joshi on 3 Nov · accepted by Suman the same day, signed at the desk</span></div>'
        + bar + tbl + (f'<div style="color: var(--text2)">Paid NPR 3,500 · NPR 17,000 to go · estimate valid to 3 Feb 2027</div>' if money else '')),
        right=('' if role == RO else btn('Edit plan', 'neutral', 32) if role == PR else btn('Print estimate', 'neutral', 32, 'pdf')), gap=12)
    p2 = box('Scaling every 6 months', (
        f'<div style="display: flex; gap: 6px; align-items: center; flex-wrap: wrap">{chip("Proposed", "yellow")}<span style="color: var(--text2)">Dr. Ritu Joshi · 3 Nov · not accepted yet</span></div>'
        + '<div style="color: var(--text2)">Next due: April 2027. The Follow-up agent reminds him a month before, when recall is on.</div>'), right=('' if role == RO else btn('Mark accepted', 'neutral', 32)), gap=10)
    new = btn('New plan', 'primary', 36, 'plus') if role == PR else ''
    return f'<div style="display: flex; align-items: center"><span style="flex: 1 1 auto; color: var(--text2)">Plans are drafted from the signed note and changed by the practitioner.</span>{new}</div>' + p1 + p2


# ---------------------------------------------------------------- documents and photos

def thumb(label, sub, dark=True, locked=False, scribe=''):
    bg = '#2b2b2b' if dark else '#d9c9bd'
    if locked:
        img = (f'<div role="img" aria-label="{label}, hidden" style="height: 120px; border-radius: 10px; background: var(--neutral); display: flex; align-items: center; justify-content: center; color: var(--text2)">{svg("lock", 20, 1.8)}</div>')
    else:
        img = f'<div role="img" aria-label="{label}" style="height: 120px; border-radius: 10px; background: {bg}"></div>'
    s = f'<div style="display: flex; gap: 6px; align-items: flex-start; margin-top: 4px">{chip("Scribe", "agent")}<span style="font-size: 12px">{scribe}</span></div>' if scribe and not locked else ''
    return (f'<a href="#" style="display: flex; flex-direction: column; gap: 4px; text-decoration: none; color: var(--text)">{img}<span style="font-weight: 500">{label}</span><span style="color: var(--text2); font-size: 12px">{sub}</span>{s}</a>')


def docs(role):
    clin = role in CLINICAL
    filt = ''.join(f'<button type="button" aria-pressed="{"true" if f == "All" else "false"}" style="height: 28px; padding: 0 10px; border-radius: 10px; border: 0; font-size: 12px; font-weight: 500; '
                   f'background: {"var(--neutral)" if f == "All" else "transparent"}; color: {"var(--text)" if f == "All" else "var(--text2)"}">{f}</button>'
                   for f in ('All', 'X-rays 2', 'Photos 4', 'Documents 3'))
    up = '' if role == RO else btn('Add from phone', 'neutral', 32) + btn('Upload', 'primary', 32, 'upload')
    bar = f'<div style="display: flex; align-items: center; gap: 4px">{filt}<span style="flex: 1 1 auto"></span><div style="display: flex; gap: 8px">{up}</div></div>'
    grid = 'display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 16px'
    g1 = (f'<div style="font-weight: 600">3 Nov · X-ray and check-up</div><div style="{grid}">'
          + thumb('OPG', 'Dr. Ritu Joshi · 3:48 pm', locked=not clin, scribe='Partly erupted 18, mesioangular. Roots near the sinus floor.')
          + thumb('Periapical, 18', 'Dr. Ritu Joshi · 3:50 pm', locked=not clin) + '</div>')
    g2 = (f'<div style="display: flex; align-items: center; gap: 8px"><span style="font-weight: 600; flex: 1 1 auto">12 Oct · Scaling and polishing</span>' + (btn('Compare before and after', 'neutral', 28, 'compare') if clin else '') + '</div>'
          f'<div style="{grid}">' + thumb('Before scaling', 'Kabita Lama · front', dark=False, locked=not clin) + thumb('After scaling', 'Kabita Lama · front', dark=False, locked=not clin)
          + thumb('Before scaling', 'Kabita Lama · lower', dark=False, locked=not clin) + thumb('After scaling', 'Kabita Lama · lower', dark=False, locked=not clin) + '</div>')
    drow = ''.join(f'<div style="display: flex; align-items: center; gap: 12px; padding: 10px 0; border-top: 1px solid var(--line)"><span style="flex: 0 0 32px; height: 32px; border-radius: 8px; background: var(--neutral); display: flex; align-items: center; justify-content: center">{svg("pdf", 16, 1.8)}</span>'
                   f'<div style="flex: 1 1 auto"><div style="font-weight: 500">{n}</div><div style="color: var(--text2); font-size: 12px">{m}</div></div>{r}</div>'
                   for n, m, r in (('Extraction estimate, signed', 'Plan · signed at the desk · 3 Nov', ''),
                                   ('Blood sugar report (HbA1c)', 'Brought by Suman · added by Anita Karki · 20 Nov', chip('Hidden: clinical') if not clin else ''),
                                   ('Citizenship copy', 'For insurance · added by Anita Karki · 12 Mar 2023', '')))
    note = '' if clin else f'<div style="padding: 12px 14px; border-radius: 10px; background: var(--body)">{lock_line("X-rays and clinical photos are hidden for front desk. You can still upload them, and add documents the patient brings.")}</div>'
    return box('', bar + note + g1 + g2 + f'<div style="font-weight: 600">Documents</div><div style="margin-top: -8px">{drow}</div>', pad='16px 20px', gap=16)


# ---------------------------------------------------------------- forms and consents

def frow(icon, title, sub, state, acts=''):
    return (f'<div style="display: flex; align-items: center; gap: 12px; padding: 12px 0; border-top: 1px solid var(--line)"><span style="flex: 0 0 32px; height: 32px; border-radius: 8px; background: var(--neutral); display: flex; align-items: center; justify-content: center">{svg(icon, 16, 1.8)}</span>'
            f'<div style="flex: 1 1 auto; min-width: 0"><div style="font-weight: 600">{title}</div><div style="color: var(--text2)">{sub}</div></div>{state}<div style="flex: 0 0 auto; display: flex; gap: 8px">{acts}</div></div>')


def forms(role):
    ro = role == RO
    f = (frow('form', 'Extraction consent', 'Needed before today’s visit. Lists the risks: nerve, sinus, dry socket.', chip('Not signed', 'yellow'),
              '' if ro else btn('Sign at the desk', 'neutral', 32, 'tablet') + btn('Send link', 'plain', 32))
         + frow('form', 'Medical history', 'Filled by Suman from a WhatsApp link · 20 Nov, 7:42 pm · added 1 alert', chip('Filled', 'green'), btn('View', 'plain', 32))
         + frow('form', 'Treatment plan and estimate', 'Signed at the desk on the clinic tablet · 3 Nov, 4:30 pm', chip('Signed', 'green'), btn('View', 'plain', 32))
         + frow('form', 'Photo consent (before and after)', 'Not asked yet. Needed before photos are used outside his record.', chip('Not asked'), '' if ro else btn('Send', 'plain', 32)))
    forms_box = box('Forms', f'<div style="margin-bottom: -12px">{f}</div>', right=('' if ro else btn('Send or fill a form', 'neutral', 32, 'plus')))
    c = (frow('msg', 'Service messages', 'Confirmations, reminders, aftercare. From his booking phone, 12 Mar 2023. He can reply STOP.', chip('Allowed', 'green'), btn('History', 'plain', 32))
         + frow('send', 'Offers and news', 'Never asked. Only staff can record a yes, with the patient’s words.', chip('Not given'), '' if ro else btn('Record a yes', 'plain', 32))
         + frow('shield', 'Recording consultations', 'Asked at each visit. 3 Nov: agreed, recorded by Dr. Ritu Joshi at 3:31 pm. Deleted 30 days after signing.', chip('Per visit'), '')
         + frow('family', 'Family contact', 'Agreed that reminders for Sita and Aarav come to his phone · 12 Mar 2023', chip('Allowed', 'green'), ''))
    return forms_box + box('Consents', f'<div style="margin-bottom: -12px">{c}</div>')


# ---------------------------------------------------------------- money

def money(role):
    def tile(label, value, sub, tone=None):
        v = f'<span style="font-size: 24px; font-weight: 600; font-variant-numeric: tabular-nums">{value}</span>'
        return (f'<div style="flex: 1 1 0; padding: 16px 20px; border-radius: 12px; background: var(--card); border: 1px solid var(--line); display: flex; flex-direction: column; gap: 4px">'
                f'<span style="color: var(--text2); font-size: 12px; font-weight: 500">{label}</span><div style="display: flex; gap: 8px; align-items: center">{v}{chip(tone[0], tone[1]) if tone else ""}</div><span style="color: var(--text2); font-size: 12px">{sub}</span></div>')
    tiles = (f'<div style="display: flex; gap: 12px">{tile("Due now", "NPR 1,500", "From 3 Nov, X-ray and check-up")}{tile("At today’s visit", "NPR 8,000", "Extraction, if done")}'
             f'{tile("Paid to date", "NPR 24,500", "6 visits since Mar 2023")}{tile("Discounts", "NPR 1,000", "Family discount, 2 Feb")}</div>')
    rows = [('3 Nov', 'Receipt 2083/84-1121', 'X-ray and check-up', 'NPR 3,500', 'NPR 2,000 · Fonepay', chip('NPR 1,500 due', 'yellow')),
            ('12 Oct', 'Receipt 2083/84-0988', 'Scaling and polishing · Baneshwor', 'NPR 2,500', 'NPR 2,500 · cash', chip('Paid', 'green')),
            ('2 Feb', 'Receipt 2082/83-0611', 'Filling, 26 · family discount', 'NPR 5,000', 'NPR 5,000 · eSewa', chip('Paid', 'green')),
            ('12 Mar 2025', 'Receipt 2081/82-0102', 'Check-up and cleaning', 'NPR 2,000', 'NPR 2,000 · cash', chip('Paid', 'green'))]
    body = ''.join(f'<tr style="border-top: 1px solid var(--line)">{td(d, muted=True)}<td style="padding: 10px 12px">{w}<div style="color: var(--text2); font-size: 12px">{n}</div></td>{td(a, right=True)}{td(p, muted=True)}{td(s)}<td style="padding: 8px 12px; text-align: right">{btn("Receipt", "plain", 28)}</td></tr>' for d, n, w, a, p, s in rows)
    tbl = f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{th("Date")}{th("For")}{th("Amount", right=True)}{th("Paid")}{th("State")}{th("")}</tr></thead><tbody>{body}</tbody></table>'
    acts = '' if role == RO else btn('Send payment link', 'neutral', 32, 'send') + btn('Collect NPR 1,500', 'primary', 32)
    return tiles + box('Receipts and payments', tbl, right=acts, pad='16px 8px 8px') + box('Packages and memberships', f'<div style="color: var(--text2)">None. {"" if role == RO else "<a href=\"#\">Sell a package</a>"}</div>')


# ---------------------------------------------------------------- record

def record_inner(role, tab='Overview', archived=False, paused=False, confirmed=False):
    centre_html = {'Overview': lambda: overview(role, paused, archived), 'Timeline': lambda: timeline(role), 'Visits': lambda: visits(role),
                   'Treatment plans': lambda: plans(role), 'Documents and photos': lambda: docs(role), 'Forms and consents': lambda: forms(role),
                   'Money': lambda: money(role)}[tab]()
    arch = ''
    if archived:
        arch = (f'<div role="status" style="display: flex; align-items: center; gap: 12px; padding: 12px 16px; border-radius: 10px; background: #e2e2e2">{svg("archive", 18, 1.8)}'
                f'<span style="flex: 1 1 auto"><strong>Archived</strong> by Suresh Bhandari on 21 Nov: moved away. Hidden from lists; agents do not message him. His history is kept.</span>'
                f'<a href="#" style="font-weight: 600">Restore</a></div>')
    return header(role, archived, confirmed) + arch + tabbar(role, tab) + two_col(centre_html, side(role, paused, archived))


def rb(title, role, tab='Overview', **kw):
    top = kw.pop('top', '')
    cover = kw.pop('cover', '')
    return pb(title, role, record_inner(role, tab, **kw), top=top, cover=cover, h=1400)


R = 'Patient record'

def r_loading():
    head = (f'<header aria-busy="true" style="display: flex; flex-direction: column; gap: 12px">{sk("160px", 12)}<div style="display: flex; gap: 16px; align-items: center">{sk("56px", 56, 9999)}'
            f'<div style="flex: 1 1 auto; display: flex; flex-direction: column; gap: 8px">{sk("240px", 22)}{sk("520px", 14)}</div>{sk("96px", 36, 10)}{sk("120px", 36, 10)}</div>'
            f'<div style="display: flex; gap: 8px">{sk("120px", 20, 9999)}{sk("150px", 20, 9999)}{sk("90px", 20, 9999)}</div></header>')
    tabs = tabbar(FD, 'Overview')
    def sbox(n):
        return box('', sk('30%', 18) + ''.join(f'<div style="display: flex; gap: 12px; align-items: center">{sk("32px", 32, 9999)}<div style="flex: 1 1 auto; display: flex; flex-direction: column; gap: 6px">{sk("55%", 14)}{sk("80%", 12)}</div></div>' for _ in range(n)))
    inner = head + tabs + two_col(sbox(3) + sbox(2) + sbox(4), sbox(3) + sbox(4))
    return pb(f'{R} · Front desk · Loading · P3 · changes', FD, inner, h=1000)


def r_error():
    err = box('', centre('alert', 'red', 'This record did not load', 'Nothing has changed. Suman’s booking today is still on the calendar. Try again in a moment.', btn('Try again', 'neutral') + btn('Back to patients', 'plain')), pad='48px 20px')
    inner = f'<nav aria-label="Breadcrumb" style="font-size: 12px; color: var(--text2)"><a href="#" style="color: var(--text2)">Patients</a> / Patient</nav>' + err
    return pb(f'{R} · Front desk · Error · P3 · changes', FD, inner, h=900)


def r_noaccess():
    body = box('', centre('lock', 'gray', 'This patient was erased', 'Personal details were erased on 20 Nov at the patient’s written request. Clinical and money records are kept as “Erased patient P-00744” and appear in reports only.',
                          btn('Back to patients', 'neutral')), pad='48px 20px')
    inner = f'<nav aria-label="Breadcrumb" style="font-size: 12px; color: var(--text2)"><a href="#" style="color: var(--text2)">Patients</a> / P-00744</nav>' + body
    return pb(f'{R} · Front desk · Erased (no access) · P3 · new', FD, inner, h=900)


def r_confirmed():
    return rb(f'{R} · Practitioner · Alert confirmed · P3 · new', PR, confirmed=True, cover=toast('Alert confirmed: type 2 diabetes, on metformin. Everyone now sees it.'))


BOARDS = [
    ('PatRecPractitionerOverview', '', lambda: rb(f'{R} · Practitioner · Overview · P3 · changes', PR)),
    ('PatRecFrontDeskOverview', '', lambda: rb(f'{R} · Front desk · Overview (clinical hidden) · P3 · changes', FD)),
    ('PatRecPractitionerConfirmed', '', r_confirmed),
    ('PatRecPractitionerTimeline', '', lambda: rb(f'{R} · Practitioner · Timeline · P2 (messages) / P3 · new', PR, 'Timeline')),
    ('PatRecFrontDeskTimeline', '', lambda: rb(f'{R} · Front desk · Timeline (clinical hidden) · P2 / P3 · new', FD, 'Timeline')),
    ('PatRecPractitionerVisits', '', lambda: rb(f'{R} · Practitioner · Visits (one open) · P3 · changes', PR, 'Visits')),
    ('PatRecPractitionerPlans', '', lambda: rb(f'{R} · Practitioner · Treatment plans · P5 · new', PR, 'Treatment plans')),
    ('PatRecPractitionerDocs', '', lambda: rb(f'{R} · Practitioner · Documents and photos · after P3 · changes', PR, 'Documents and photos')),
    ('PatRecFrontDeskDocs', '', lambda: rb(f'{R} · Front desk · Documents and photos (clinical hidden) · after P3 · changes', FD, 'Documents and photos')),
    ('PatRecFrontDeskForms', '', lambda: rb(f'{R} · Front desk · Forms and consents · P1 (recording) / P3 · new', FD, 'Forms and consents')),
    ('PatRecManagerMoney', '', lambda: rb(f'{R} · Manager · Money · P5 · changes', MG, 'Money')),
    ('PatRecFrontDeskLoading', '', r_loading), ('PatRecFrontDeskError', '', r_error),
    ('PatRecFrontDeskPaused', '', lambda: rb(f'{R} · Front desk · Agents paused · P3 · changes', FD, paused=True, top=banner_ai())),
    ('PatRecManagerArchived', '', lambda: rb(f'{R} · Manager · Archived · P3 · new', MG, archived=True)),
    ('PatRecFrontDeskErased', '', r_noaccess),
    ('PatRecReadOnly', '', lambda: rb(f'{R} · Read-only · Overview · P3 · changes', RO)),
]

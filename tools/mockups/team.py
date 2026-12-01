# Team (/:org/team): people and their logins, shifts, leave, attendance, payroll. Phone boards are in phone_team.py.
# Today (origin, #22): a Staff list (dentists table: name, position, specialties, active), attendance marked per day by a manager
# (Present, Absent, Leave, half days, Annual, Sick, Day off), branch transfers, payroll (salary + commission - attendance deductions,
# admin only), performance scores in Reports. No user logins can be invited, changed or deactivated in the app; no shifts; leave is
# only an attendance status. Nothing there is lost.
# Added (Sadin, 2026-11-24): logins and access live in Team on one person page (invite, access level, deactivate, PIN reset); weekly
# shifts per person per branch plus one-off changes, used by the calendar and the booking agent; leave requests with yearly balances,
# approved by a manager, blocking the calendar; payslips staff can see (SSF and TDS later, not built).
# Access (SITEMAP §7): front desk no Team; practitioner sees their own schedule, leave, attendance and payslips; manager everything
# except payroll and pay; owner everything; read-only views (no pay).
# "Now" is Tue 24 Nov 2026 (9 Mangsir 2083), 11:20 am, Lalitpur.
import re
from kit import *
from agents import (FD, PR, MG, OW, RO, page, box, dialog, radio, switch, skel_rows)
from patients import th, td, inp, sel, seg2, f2, fld, sheet, toast, checkbox
from cal import dd

ICON.update({
    'plus': 'M12 5v14M5 12h14', 'chev': 'M9 6l6 6-6 6', 'left': 'M15 6l-6 6 6 6', 'download': 'M12 4v12M7 11l5 5 5-5M4 20h16',
    'mail': 'M4 6h16v12H4zM4 7l8 6 8-6', 'key': 'M15 9a4 4 0 1 0-3.9 4.9L9 16v2H7v2H4v-3l6.1-6.1A4 4 0 0 0 15 9zM16 8h.01',
    'clock': 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 7v5l3 2', 'swap': 'M7 7h13l-3-3M17 17H4l3 3', 'copy': 'M8 8h12v12H8zM4 16V4h12',
    'leave': 'M4 20h16M6 20V10l6-5 6 5v10M10 20v-5h4v5', 'doc': 'M6 3h9l4 4v14H6zM14 3v5h5M9 13h6M9 17h6',
})

T = 'Team'
SUB_MG = 'Lalitpur · 10 people · 6 working now'
TODAY = 'Tue 24 Nov'

# (ini, name, title, access, branch, today(text, tone), login(text, tone), practitioner)
PEOPLE_ROWS = [
    ('RJ', 'Dr. Ritu Joshi', 'Dentist · Orthodontics', 'Practitioner', 'Lalitpur', ('Working 9:00 am – 5:00 pm', 'green'), ('Active', ''), True),
    ('BK', 'Dr. Bishal Karki', 'Dentist · Root canals', 'Practitioner', 'Lalitpur', ('On leave · sick', 'yellow'), ('Active', ''), True),
    ('KL', 'Kabita Lama', 'Hygienist', 'Practitioner', 'Lalitpur', ('Late · in at 10:14 am', 'yellow'), ('Active', ''), True),
    ('PS', 'Dr. Pratik Shrestha', 'Oral surgeon · visiting', 'No login', 'Lalitpur, Baneshwor', ('Thursdays only', 'gray'), ('No login', 'gray'), True),
    ('AS', 'Dr. Anil Sharma', 'Dentist · Owner', 'Owner', 'All branches', ('At Baneshwor today', 'gray'), ('Active', ''), True),
    ('SB', 'Suresh Bhandari', 'Clinic manager', 'Manager', 'Lalitpur', ('Working 9:00 am – 6:00 pm', 'green'), ('Active', ''), False),
    ('AK', 'Anita Karki', 'Front desk', 'Front desk', 'Lalitpur', ('Working 8:30 am – 5:00 pm', 'green'), ('Active', ''), False),
    ('SM', 'Sarita Maharjan', 'Front desk', 'Front desk', 'Lalitpur', ('Day off', 'gray'), ('Active', ''), False),
    ('RT', 'Ramesh Thapa', 'Dental assistant', 'No login', 'Lalitpur', ('Working 9:00 am – 5:00 pm', 'green'), ('No login', 'gray'), False),
    ('PJ', 'Prakash Joshi', 'Accountant', 'Read-only', 'All branches', ('—', ''), ('Invited · not joined', 'yellow'), False),
]


def tabs_bar(sel_tab, role, leave_n=2):
    items = [('People', ''), ('Schedule', ''), ('Leave', str(leave_n) if role in (MG, OW) and leave_n else ''), ('Attendance', '')]
    if role == OW:
        items.append(('Payroll', ''))
    out = []
    for t, n in items:
        on = t == sel_tab
        c = (f'<span style="display: inline-flex; align-items: center; height: 20px; padding: 0 7px; border-radius: 9999px; font-size: 12px; font-weight: 500; '
             f'background: var(--accent); color: #ffffff">{n}</span>') if n else ''
        out.append(f'<a href="#" role="tab" aria-selected="{"true" if on else "false"}" style="flex: 0 0 auto; height: 40px; display: inline-flex; align-items: center; gap: 6px; '
                   f'text-decoration: none; white-space: nowrap; font-weight: {600 if on else 500}; color: {"var(--text)" if on else "var(--text2)"}; '
                   f'border-bottom: 2px solid {"#1b1b1b" if on else "transparent"}">{t}{c}</a>')
    return f'<div role="tablist" aria-label="Team" style="display: flex; gap: 24px; border-bottom: 1px solid var(--line); margin-top: -8px">{"".join(out)}</div>'


def head(title, sub, right=''):
    return (f'<div style="display: flex; align-items: center; gap: 12px"><div style="flex: 1 1 auto; min-width: 0"><h1 style="margin: 0; font-size: 24px; font-weight: 600; line-height: 1.25">{title}</h1>'
            f'<div style="color: var(--text2)">{sub}</div></div><div style="display: flex; gap: 8px; align-items: center">{right}</div></div>')


def crumb(parts):
    return f'<nav aria-label="Breadcrumb" style="font-size: 12px; color: var(--text2); margin-bottom: -16px">{" / ".join(parts)}</nav>'


def tb(title, role, inner, cover='', h=1000, minh=0, badge=None):
    n = {FD: 6, PR: 2, MG: 6, OW: 9, RO: 0}[role] if badge is None else badge
    html = board(title, role, n, page(inner), cover=cover, active='Team', h=h)
    cur = int(re.search(r'"height":(\d+)', html).group(1))
    if minh > cur:
        html = html.replace(f'height: {cur}px; overflow: hidden', f'height: {minh}px; overflow: hidden').replace(f'"height":{cur}', f'"height":{minh}')
    return html


def note(text, tone='gray'):
    bg = {'gray': 'var(--neutral)', 'yellow': '#fff4d6', 'red': '#ffe9e6', 'agent': 'var(--agent-muted)'}[tone]
    return f'<div style="padding: 10px 14px; border-radius: 10px; background: {bg}; display: flex; gap: 10px; align-items: flex-start">{text}</div>'


def access_chip(a):
    return chip(a, 'gray') if a != 'No login' else '<span style="color: var(--text2)">—</span>'


# ---------------------------------------------------------------- People list

def people_toolbar(role, branch='Lalitpur', value=''):
    s = (f'<label style="flex: 0 0 300px; display: flex; align-items: center; gap: 8px; height: 36px; box-sizing: border-box; padding: 0 12px; border-radius: 10px; '
         f'border: 1px solid rgba(0,0,0,0.16); background: var(--card); color: #6a6a6a">{svg("search", 16, 1.8)}<span>{value or "Search name, phone or email"}</span></label>')
    return (f'<div style="display: flex; gap: 8px; align-items: center; flex-wrap: wrap">{s}{dd(branch)}{dd("Access: all")}{dd("Today: all")}'
            f'<span style="flex: 1 1 auto"></span><span style="color: var(--text2); font-size: 12px">Show deactivated</span>{switch(False, "Show deactivated people")}</div>')


def people_table(rows, role, hover=None):
    head_ = (th('Person', w='300px') + th('Access') + th('Branch') + th(f'Today, {TODAY}') + th('Login') + th('', right=True, w='48px'))
    body = []
    for i, r in enumerate(rows):
        ini, name, title, access, branch, today, login, prac = r
        bg = 'background: rgba(0,0,0,0.03); ' if i == hover else ''
        tchip = chip(today[0], today[1]) if today[1] else f'<span style="color: var(--text2)">{today[0]}</span>'
        lchip = chip(login[0], login[1]) if login[1] else f'<span>{login[0]}</span>'
        who = (f'<div style="display: flex; align-items: center; gap: 10px">{avatar(ini, 32)}<div style="min-width: 0"><a href="#" style="font-weight: 600; text-decoration: none">{name}</a>'
               f'<div style="color: var(--text2); font-size: 12px">{title}{" · takes bookings" if prac else ""}</div></div></div>')
        more = iconbtn('more', f'More for {name}') if role in (MG, OW) else ''
        body.append(f'<tr style="{bg}border-top: 1px solid var(--line)">{td(who)}{td(access_chip(access))}{td(branch, muted=True)}{td(tchip)}{td(lchip)}{td(more, right=True)}</tr>')
    return f'<table style="width: 100%; border-collapse: collapse">{"<thead><tr>" + head_ + "</tr></thead>"}<tbody>{"".join(body)}</tbody></table>'


def today_strip():
    def t(label, v, sub):
        return (f'<div style="flex: 1 1 0; padding: 14px 18px; border-radius: 12px; background: var(--card); border: 1px solid var(--line)"><div style="color: var(--text2); font-size: 12px; font-weight: 500">{label}</div>'
                f'<div style="font-size: 24px; font-weight: 600; font-variant-numeric: tabular-nums">{v}</div><div style="color: var(--text2); font-size: 12px">{sub}</div></div>')
    return (f'<div style="display: flex; gap: 12px">{t("Working now", "6", "of 8 due in today")}{t("Late", "1", "Kabita Lama, in at 10:14 am")}'
            f'{t("On leave", "1", "Dr. Bishal Karki, sick, today only")}{t("Practitioners free after 2 pm", "2", "Dr. Ritu Joshi, Kabita Lama")}</div>')


def people_right(role):
    if role not in (MG, OW):
        return ''
    return btn('Export', 'neutral', 36, 'download') + btn('Add person', 'primary', 36, 'plus')


def people_inner(role=MG, rows=PEOPLE_ROWS, hover=None, branch='Lalitpur', sub=SUB_MG):
    lst = box('', f'<div style="padding: 0 12px">{people_toolbar(role, branch)}</div>{people_table(rows, role, hover)}'
              f'<div style="padding: 8px 12px 0; border-top: 1px solid var(--line); color: var(--text2); font-size: 12px">10 people at Lalitpur · Dr. Anil Sharma and Prakash Joshi work at every branch</div>',
              pad='16px 8px 12px', gap=10)
    return head(T, sub, people_right(role)) + tabs_bar('People', role) + today_strip() + lst


def p_manager():
    return tb(f'{T} · People · Manager · Normal · P3 · new', MG, people_inner(MG, hover=0), h=1000)


ALL_ROWS = PEOPLE_ROWS[:3] + [
    ('NB', 'Dr. Nabin Bista', 'Dentist · Children', 'Practitioner', 'Baneshwor', ('Working 10:00 am – 6:00 pm', 'green'), ('Active', ''), True),
    ('MG', 'Mina Gurung', 'Clinic manager', 'Manager', 'Baneshwor', ('Working 9:00 am – 6:00 pm', 'green'), ('Active', ''), False),
] + PEOPLE_ROWS[3:]


def p_owner():
    inner = people_inner(OW, rows=ALL_ROWS, branch='All branches', sub='Bright Smile · 2 branches · 17 people · 11 working now')
    inner = inner.replace('10 people at Lalitpur · Dr. Anil Sharma and Prakash Joshi work at every branch', '1–12 of 17 · sorted by branch, then name')
    return tb(f'{T} · People · Owner · All branches · P3 · new', OW, inner, h=1080)


def p_loading():
    row = (f'<div style="display: flex; gap: 16px; align-items: center; padding: 12px; border-top: 1px solid var(--line)">{sk("32px", 32, 9999)}'
           f'<div style="flex: 0 0 240px; display: flex; flex-direction: column; gap: 6px">{sk("70%", 14)}{sk("50%", 12)}</div>{sk("90px", 20, 9999)}{sk("90px", 12)}{sk("170px", 20, 9999)}{sk("60px", 12)}</div>')
    tiles = '<div style="display: flex; gap: 12px">' + (f'<div style="flex: 1 1 0; padding: 14px 18px; border-radius: 12px; background: var(--card); border: 1px solid var(--line); display: flex; flex-direction: column; gap: 8px">{sk("50%", 12)}{sk("30%", 24)}</div>' * 4) + '</div>'
    lst = box('', f'<div style="padding: 0 12px">{people_toolbar(MG)}</div><div aria-busy="true" aria-label="Loading people">{row * 8}</div>', pad='16px 8px 12px', gap=10)
    return tb(f'{T} · People · Manager · Loading · P3 · new', MG, head(T, 'Lalitpur', people_right(MG)) + tabs_bar('People', MG) + tiles + lst)


def p_error():
    err = centre('alert', 'red', 'The team list did not load', 'Nothing has changed. Bookings and the calendar still work. Try again in a moment.', btn('Try again', 'neutral'))
    lst = box('', f'<div style="padding: 0 12px">{people_toolbar(MG)}</div>{err}', pad='16px 8px 12px', gap=10)
    return tb(f'{T} · People · Manager · Error · P3 · new', MG, head(T, 'Lalitpur', people_right(MG)) + tabs_bar('People', MG) + lst, h=900)


def p_empty():
    body = centre('user', 'gray', 'Only you so far', 'Add the people who work at Lalitpur. Practitioners get a column in the calendar, and anyone you invite gets their own login.',
                  btn('Add person', 'primary', 36, 'plus'))
    rows = [PEOPLE_ROWS[4]]
    lst = box('', f'<div style="padding: 0 12px">{people_toolbar(OW)}</div>{people_table(rows, OW)}{body}', pad='16px 8px 12px', gap=10)
    return tb(f'{T} · People · Owner · New clinic (empty) · P3 · new', OW, head(T, 'Lalitpur · 1 person', people_right(OW)) + tabs_bar('People', OW, 0) + lst, h=900)


def p_readonly():
    inner = people_inner(RO, branch='All branches', sub='Bright Smile · 2 branches · 17 people · you can view, not change')
    return tb(f'{T} · People · Read-only · P3 · new', RO, inner.replace('Lalitpur · 10 people', 'All branches'), h=1000)


# ---------------------------------------------------------------- Person page

def person_head(name, ini, line, chips, right):
    return (f'<div style="display: flex; align-items: center; gap: 16px">{avatar(ini, 56)}<div style="flex: 1 1 auto; min-width: 0">'
            f'<h1 style="margin: 0; font-size: 24px; font-weight: 600; line-height: 1.25">{name}</h1><div style="color: var(--text2)">{line}</div>'
            f'<div style="display: flex; gap: 6px; margin-top: 6px; flex-wrap: wrap">{chips}</div></div><div style="display: flex; gap: 8px">{right}</div></div>')


def ptabs(sel_t, items):
    out = []
    for t in items:
        on = t == sel_t
        out.append(f'<a href="#" role="tab" aria-selected="{"true" if on else "false"}" style="height: 40px; display: inline-flex; align-items: center; text-decoration: none; '
                   f'font-weight: {600 if on else 500}; color: {"var(--text)" if on else "var(--text2)"}; border-bottom: 2px solid {"#1b1b1b" if on else "transparent"}">{t}</a>')
    return f'<div role="tablist" style="display: flex; gap: 24px; border-bottom: 1px solid var(--line); margin-top: -8px">{"".join(out)}</div>'


def kvrow(k, v, act='', kw=150):
    return (f'<div style="display: flex; gap: 12px; align-items: center; padding: 8px 0; border-top: 1px solid var(--line)"><span style="flex: 0 0 {kw}px; color: var(--text2)">{k}</span>'
            f'<span style="flex: 1 1 auto">{v}</span>{act}</div>')


def week_mini(days):
    cells = []
    for d, v, tone in days:
        bg = {'on': 'var(--neutral)', 'off': 'transparent', 'leave': '#fff4d6'}[tone]
        cells.append(f'<div style="flex: 1 1 0; padding: 8px; border-radius: 8px; background: {bg}; border: 1px solid var(--line); min-width: 0"><div style="font-size: 12px; color: var(--text2)">{d}</div>'
                     f'<div style="font-weight: 500; font-size: 12px; white-space: nowrap">{v}</div></div>')
    return f'<div style="display: flex; gap: 6px">{"".join(cells)}</div>'


RITU_WEEK = [('Sun', '9–5', 'on'), ('Mon', '9–5', 'on'), ('Tue', '9–5', 'on'), ('Wed', '9–1', 'on'), ('Thu', '9–5', 'on'), ('Fri', '9–5', 'on'), ('Sat', 'Off', 'off')]


def balance(label, used, total):
    pct = int(used * 100 / total)
    return (f'<div style="display: flex; flex-direction: column; gap: 6px"><div style="display: flex"><span style="flex: 1 1 auto">{label}</span>'
            f'<span style="font-variant-numeric: tabular-nums"><b>{total - used}</b> of {total} days left</span></div>'
            f'<div role="progressbar" aria-valuenow="{used}" aria-valuemax="{total}" aria-label="{label} used" style="height: 8px; border-radius: 9999px; background: #e2e2e2; overflow: hidden">'
            f'<div style="width: {pct}%; height: 100%; background: #1b1b1b"></div></div></div>')


def access_card(role, state='active'):
    if role == RO:
        rows = kvrow('Access', chip('Practitioner')) + kvrow('Login', 'ritu.joshi@brightsmile.com.np · last in today 8:52 am')
        return box('Login and access', rows)
    if state == 'active':
        rows = (kvrow('Access', chip('Practitioner'), btn('Change', 'plain', 28), 90) + kvrow('Branches', 'Lalitpur', btn('Change', 'plain', 28), 90)
                + kvrow('Login', 'ritu.joshi@brightsmile.com.np<div style="color: var(--text2); font-size: 12px">Last in today 8:52 am · on her phone and the Lalitpur desk</div>', '', 90)
                + kvrow('PIN', 'Set · 4 digits', btn('Reset PIN', 'plain', 28, 'key'), 90))
        foot = f'<div style="display: flex; gap: 8px; padding-top: 8px; border-top: 1px solid var(--line)">{btn("Deactivate", "neutral", 32)}</div>'
        what = f'<div style="color: var(--text2); font-size: 12px">Practitioner: her calendar and patients, full clinical records, her own schedule, leave and payslips. No money screens. <a href="#">What each access level can do</a></div>'
        return box('Login and access', rows + what + foot)
    return ''


def overview_body(role, self_view=False):
    prof = (kvrow('Shows as', 'Dr. Ritu Joshi · Dentist') + kvrow('Specialties', chip('Orthodontics') + ' ' + chip('Braces') + ' ' + chip('General'))
            + kvrow('Treatments', 'All 46 except Implants and Wisdom tooth extraction', btn('Edit', 'plain', 28) if role in (MG, OW) else '')
            + kvrow('Phone', '98510 66120') + kvrow('Joined', '12 Baisakh 2080 (25 Apr 2023)') + kvrow('NMC number', '18342'))
    left = box('Profile', prof, btn('Edit profile', 'neutral', 32) if role in (MG, OW) else '')
    sched = box('This week', week_mini(RITU_WEEK) + f'<div style="color: var(--text2); font-size: 12px">Lalitpur · weekly pattern since 1 Shrawan · Wed half day</div>',
                f'<a href="#">Open schedule</a>')
    leave = box('Leave this year', balance('Annual leave', 6, 18) + balance('Sick leave', 2, 12)
                + f'<div style="display: flex; gap: 8px; align-items: center">{chip("Approved", "green")}<span>Annual leave · Mon 14 – Tue 15 Dec (2 days)</span></div>',
                btn('Request leave', 'neutral', 32) if self_view else '')
    att = box('Attendance, Mangsir', f'<div style="display: flex; gap: 24px"><div><div style="font-size: 24px; font-weight: 600">8</div><div style="color: var(--text2); font-size: 12px">days present of 8 so far</div></div>'
              f'<div><div style="font-size: 24px; font-weight: 600">1</div><div style="color: var(--text2); font-size: 12px">late (after 9:10 am)</div></div>'
              f'<div><div style="font-size: 24px; font-weight: 600">0</div><div style="color: var(--text2); font-size: 12px">absent</div></div></div>')
    right = [access_card(role)] if role in (OW, MG, RO) and not self_view else []
    if role == OW or self_view:
        right.append(box('Pay', kvrow('Salary', 'NPR 95,000 a month', '', 90) + kvrow('Commission', '10% of her paid treatments', '', 90)
                         + kvrow('Last payslip', 'Kartik 2083 · NPR 1,12,450 net', '<a href="#">Open</a>', 90),
                         '' if self_view else btn('Edit', 'plain', 28)))
    return (f'<div style="display: grid; grid-template-columns: 1fr 380px; gap: 24px; align-items: start"><div style="display: flex; flex-direction: column; gap: 24px">{left}{sched}{att}</div>'
            f'<div style="display: flex; flex-direction: column; gap: 24px">{leave}{"".join(right)}</div></div>')


def person(role, self_view=False):
    chips = chip('Practitioner') + chip('Working today 9:00 am – 5:00 pm', 'green')
    tabs = ['Overview', 'Schedule', 'Leave', 'Attendance'] + (['Pay'] if role == OW or self_view else []) + ['Performance']
    right = '' if role in (RO,) or self_view else btn('Message', 'neutral', 36) + iconbtn('more', 'More actions')
    if self_view:
        right = btn('Request leave', 'primary', 36, 'plus')
    cr = '' if self_view else crumb(['<a href="#" style="color: var(--text2)">Team</a>', 'Dr. Ritu Joshi'])
    title = 'My work' if self_view else 'Dr. Ritu Joshi'
    return cr + person_head(title if self_view else 'Dr. Ritu Joshi', 'RJ', 'Dentist · Orthodontics · Lalitpur', chips, right) + ptabs('Overview', tabs) + overview_body(role, self_view)


def r_owner():
    return tb(f'{T} · Person · Owner · Practitioner, overview · P3 · new', OW, person(OW), h=1180)


def r_manager():
    return tb(f'{T} · Person · Manager · Practitioner, overview (no pay) · P3 · new', MG, person(MG), h=1080)


def r_self():
    return tb(f'{T} · My work · Practitioner · Own page · P3 · new', PR, person(PR, self_view=True), h=1080)


def r_readonly():
    return tb(f'{T} · Person · Read-only · P3 · new', RO, person(RO), h=1080)


def r_frontdesk_nolink():
    body = centre('lock', 'gray', 'Team is for managers and the owner', 'Your schedule, leave and payslips are under your name, at the bottom of the sidebar.', btn('Open my work', 'neutral'))
    return tb(f'{T} · Front desk · Opened a Team link · P3 · new', FD, box('', body), h=900)


# ---------------------------------------------------------------- add person, access, deactivate, PIN

def add_body():
    acc = (radio(False, 'Owner', 'Everything, including pay, AI and closing days. Only an owner can add another owner.')
           + radio(False, 'Manager', 'Runs the branch: calendar, patients, money, team. No payroll.')
           + radio(False, 'Front desk', 'Calendar, inbox, patients (no clinical notes), money at the desk.')
           + radio(True, 'Practitioner', 'Own calendar and patients, full clinical records. No money screens.')
           + radio(False, 'Read-only', 'Can see what you choose. Changes nothing.')
           + radio(False, 'No login', 'For people who don\'t use ClinicMD, e.g. an assistant on payroll or a visiting surgeon who only appears in the calendar.'))
    return (f2(fld('Full name', inp('Dr. Sujata Rana'), req=True), fld('Job title', inp('Dentist')))
            + f2(fld('Email', inp('sujata.rana@gmail.com'), 'The invite goes here.', req=True), fld('Phone', inp('<span style="color: var(--text2)">+977</span> 98412 30577')))
            + fld('Branches', f'<div style="display: flex; gap: 8px">{chip("Lalitpur")}{chip("Baneshwor")}<a href="#" style="font-size: 12px">Change</a></div>', 'Works at both. Her shifts say where she is each day.')
            + fld('Access level', f'<div style="display: flex; flex-direction: column; gap: 8px">{acc}</div>', req=True)
            + f'<div style="display: flex; align-items: center; gap: 12px; padding: 12px 14px; border-radius: 12px; border: 1px solid var(--line)">'
              f'<div style="flex: 1 1 auto"><div style="font-weight: 600">Takes bookings</div><div style="color: var(--text2); font-size: 12px">Gets a calendar column and a practitioner profile. You choose her treatments and shifts next.</div></div>{switch(True, "Takes bookings")}</div>')


def a_add():
    foot = btn('Cancel', 'plain') + '<span style="flex: 1 1 auto"></span>' + btn('Save without invite', 'neutral') + btn('Send invite', 'primary', 36, 'mail')
    return tb(f'{T} · Owner · Add person · P3 · new', OW, people_inner(OW), cover=sheet('Add person', 'Bright Smile. They get an email to set a password, then a 4-digit PIN for the desk.', add_body(), foot, 600), h=1000, minh=1240)


def a_invited():
    rows = [PEOPLE_ROWS[0], ('SR', 'Dr. Sujata Rana', 'Dentist', 'Practitioner', 'Lalitpur, Baneshwor', ('No shifts yet', 'yellow'), ('Invited · sent 11:22 am', 'yellow'), True)] + PEOPLE_ROWS[1:]
    inner = people_inner(OW, rows=rows)
    return tb(f'{T} · Owner · Invite sent · P3 · new', OW, inner, cover=toast('Invite sent to sujata.rana@gmail.com. Add her shifts so patients can book her.', undo=False)
              .replace('</div>', f'<a href="#" style="color: #ffffff; font-weight: 600">Add shifts</a></div>', 1), h=1060)


def a_access():
    body = (f'<p style="margin: 0">Kabita Lama is a <b>Practitioner</b> today.</p>'
            + radio(False, 'Practitioner', 'Own calendar and patients, full clinical records. No money screens.')
            + radio(True, 'Manager', 'Adds money, team (no payroll) and agent settings for Lalitpur.')
            + note(f'{svg("alert", 16, 2)}<span>She keeps her calendar column and her bookings. The change is logged, and she is signed out of other devices so the new access applies straight away.</span>'))
    return tb(f'{T} · Owner · Change access level · P3 · new', OW, person(OW).replace('Dr. Ritu Joshi', 'Kabita Lama', 2),
              cover=dialog('Change access for Kabita Lama', body, btn('Cancel', 'plain') + btn('Make manager', 'primary')), h=1180)


def a_deactivate():
    rows = ''.join(f'<div style="display: flex; gap: 12px; padding: 8px 0; border-top: 1px solid var(--line)"><span style="flex: 0 0 150px; color: var(--text2)">{d}</span><span style="flex: 1 1 auto">{p}</span>{sel("Dr. Ritu Joshi", "190px")}</div>'
                   for d, p in [('Thu 26 Nov, 10:00 am', 'Pooja Shrestha · Root canal, visit 2'), ('Thu 26 Nov, 2:30 pm', 'Sanjay Manandhar · Crown fit'), ('Mon 30 Nov, 11:00 am', 'Gita Tamang · Check-up')])
    body = (f'<p style="margin: 0">Dr. Bishal Karki can\'t sign in after this. His records, notes and pay history stay. You can turn him back on later.</p>'
            f'<div><div style="font-weight: 600">3 future bookings need another practitioner</div>{rows}</div>'
            + f'<label style="display: flex; gap: 10px; align-items: center">{checkbox(True, "Tell the patients")}<span>Tell the 3 patients about the new practitioner</span>{chip("Follow-up agent", "agent")}</label>'
            + fld('Last working day', inp('Fri 27 Nov 2026', w='220px')))
    return tb(f'{T} · Owner · Deactivate (bookings to move) · P3 · new', OW, people_inner(OW),
              cover=dialog('Deactivate Dr. Bishal Karki', body, btn('Cancel', 'plain') + btn('Move 3 bookings and deactivate', 'primary'), 620), h=1000)


def a_pin():
    code = ''.join(f'<span style="width: 48px; height: 56px; border-radius: 10px; background: var(--neutral); display: inline-flex; align-items: center; justify-content: center; font-size: 26px; font-weight: 600">{c}</span>' for c in '4817')
    body = (f'<p style="margin: 0">Give this temporary PIN to Anita Karki in person. It works once, then she picks her own.</p>'
            f'<div style="display: flex; gap: 8px; justify-content: center; padding: 8px 0">{code}</div>'
            + note(f'{svg("lock", 16, 2)}<span>You won\'t see it again. It isn\'t stored anywhere we can read, and the reset is logged. After 5 wrong tries the PIN locks for 15 minutes.</span>'))
    return tb(f'{T} · Owner · PIN reset (temporary PIN, shown once) · P3 · new', OW, people_inner(OW), cover=dialog('Temporary PIN for Anita Karki', body, btn('Done', 'primary')), h=1000)


# ---------------------------------------------------------------- Schedule

DAYS = [('Sun', '22'), ('Mon', '23'), ('Tue', '24'), ('Wed', '25'), ('Thu', '26'), ('Fri', '27'), ('Sat', '28')]


def shift(text, kind='on', sub=''):
    st = {'on': 'background: var(--neutral); border: 1px solid var(--line)', 'leave': 'background: #fae19e; color: #4b3900',
          'off': 'background: transparent; color: var(--text2); border: 1px dashed rgba(0,0,0,0.16)', 'change': 'background: var(--card); border: 2px solid #1b1b1b',
          'other': 'background: transparent; border: 1px solid var(--line); color: var(--text2)', 'pending': 'background: #fff4d6; border: 1px dashed #8a5a00; color: #4b3900'}[kind]
    s = f'<div style="font-size: 11px; color: inherit; opacity: 0.8">{sub}</div>' if sub else ''
    return f'<div style="padding: 6px 8px; border-radius: 8px; {st}; font-size: 12px; font-weight: 500; white-space: nowrap; overflow: hidden">{text}{s}</div>'


SCHED = [
    ('RJ', 'Dr. Ritu Joshi', 'Dentist', [('9–5',), ('9–5',), ('9–5',), ('9–1', 'on', 'half day'), ('9–5',), ('9–5',), ('Off', 'off')]),
    ('BK', 'Dr. Bishal Karki', 'Dentist', [('10–6',), ('10–6',), ('Sick', 'leave', 'today'), ('10–6',), ('10–6',), ('10–6',), ('Off', 'off')]),
    ('KL', 'Kabita Lama', 'Hygienist', [('10–6',), ('10–6',), ('10–6',), ('10–6',), ('Off', 'off'), ('10–6',), ('10–2', 'change', 'extra day')]),
    ('PS', 'Dr. Pratik Shrestha', 'Visiting', [('—', 'off'), ('—', 'off'), ('—', 'off'), ('—', 'off'), ('11–4',), ('—', 'off'), ('—', 'off')]),
    ('AS', 'Dr. Anil Sharma', 'Owner', [('Baneshwor', 'other'), ('9–1',), ('Baneshwor', 'other'), ('Baneshwor', 'other'), ('9–1',), ('Baneshwor', 'other'), ('Off', 'off')]),
    ('SB', 'Suresh Bhandari', 'Manager', [('9–6',), ('9–6',), ('9–6',), ('9–6',), ('9–6',), ('9–6',), ('Off', 'off')]),
    ('AK', 'Anita Karki', 'Front desk', [('8:30–5',), ('8:30–5',), ('8:30–5',), ('8:30–5',), ('8:30–5',), ('Off', 'off'), ('10–4',)]),
    ('SM', 'Sarita Maharjan', 'Front desk', [('10–6:30',), ('10–6:30',), ('Off', 'off'), ('10–6:30',), ('10–6:30',), ('10–6:30',), ('Off', 'off')]),
    ('RT', 'Ramesh Thapa', 'Assistant', [('9–5',), ('9–5',), ('9–5',), ('9–5',), ('9–5',), ('9–5',), ('Off', 'off')]),
]


def sched_grid(rows=SCHED, cover_row=True, hi=None):
    hd = '<div></div>' + ''.join(f'<div style="padding: 6px 8px; font-size: 12px; color: var(--text2); {"font-weight: 700; color: var(--text)" if d == "Tue" else ""}">{d} {n}{" · today" if d == "Tue" else ""}</div>' for d, n in DAYS)
    out = [hd]
    for i, (ini, name, title, cells) in enumerate(rows):
        bg = 'background: rgba(0,0,0,0.03); ' if i == hi else ''
        out.append(f'<div style="{bg}display: flex; gap: 8px; align-items: center; padding: 4px 0">{avatar(ini, 28)}<div style="min-width: 0"><div style="font-weight: 600; font-size: 13px; white-space: nowrap">{name}</div><div style="color: var(--text2); font-size: 11px">{title}</div></div></div>')
        for c in cells:
            out.append(f'<div style="{bg}padding: 4px 0">{shift(*c)}</div>')
    if cover_row:
        cov = ['3 of 3', '3 of 3', '2 of 3', '3 of 3', '3 of 3', '3 of 3', '1 of 3']
        out.append('<div style="padding: 8px 0; font-weight: 600; font-size: 12px; border-top: 1px solid var(--line)">Chairs with a practitioner</div>')
        for c in cov:
            tone = 'yellow' if c.startswith(('1', '2')) else 'gray'
            out.append(f'<div style="padding: 8px 0; border-top: 1px solid var(--line)">{chip(c, tone)}</div>')
    return f'<div style="display: grid; grid-template-columns: 200px repeat(7, 1fr); column-gap: 6px; align-items: center">{"".join(out)}</div>'


def sched_inner(role=MG, cover_grid=True):
    tool = (f'<div style="display: flex; gap: 8px; align-items: center">{iconbtn("left", "Previous week")}{iconbtn("chev", "Next week")}'
            f'<span style="font-weight: 600">22 – 28 Nov 2026 · 7 – 13 Mangsir 2083</span><span style="flex: 1 1 auto"></span>{dd("Lalitpur")}{dd("Everyone")}'
            + (btn('Copy last week', 'neutral', 36, 'copy') + btn('Change a day', 'primary', 36, 'plus') if role in (MG, OW) else '') + '</div>')
    legend = (f'<div style="display: flex; gap: 16px; color: var(--text2); font-size: 12px; align-items: center">'
              f'<span style="display: inline-flex; gap: 6px; align-items: center"><span style="width: 14px; height: 14px; border-radius: 4px; background: var(--neutral); border: 1px solid var(--line)"></span>Weekly pattern</span>'
              f'<span style="display: inline-flex; gap: 6px; align-items: center"><span style="width: 14px; height: 14px; border-radius: 4px; border: 2px solid #1b1b1b"></span>Changed for this day</span>'
              f'<span style="display: inline-flex; gap: 6px; align-items: center"><span style="width: 14px; height: 14px; border-radius: 4px; background: #fae19e"></span>Leave</span>'
              f'<span>Patients can only be booked inside a practitioner\'s shift. The booking agent uses the same hours.</span></div>')
    g = box('', tool + sched_grid() + legend, pad='16px 20px')
    att = box('Needs a look', f'<div style="display: flex; gap: 12px; align-items: center">{chip("Sat 28 Nov", "yellow")}<span style="flex: 1 1 auto">Only Kabita Lama is in from 10 am to 2 pm, and she is a hygienist. 2 patients are booked for fillings.</span>{btn("Open Saturday", "neutral", 32)}</div>')
    return head(T, 'Lalitpur · shifts and who is in', '') + tabs_bar('Schedule', role) + att + g


def s_week():
    return tb(f'{T} · Schedule · Manager · Week · P3 · new', MG, sched_inner(MG), h=1000)


def pattern_body():
    def row(d, on, a, b, extra=''):
        return (f'<div style="display: flex; gap: 12px; align-items: center; padding: 6px 0; border-top: 1px solid var(--line)"><span style="flex: 0 0 48px; font-weight: 600">{d}</span>{switch(on, d + " working")}'
                + (f'{inp(a, w="110px")}<span>to</span>{inp(b, w="110px")}{sel("Lalitpur", "150px")}{extra}' if on else '<span style="color: var(--text2)">Day off</span>') + '</div>')
    return (fld('Applies from', f'<div style="display: flex; gap: 8px">{inp("Sun 29 Nov 2026", w="200px")}{seg2(["Every week", "Every 2 weeks"], "Every week")}</div>', 'Shifts already changed for a single day keep their change.')
            + '<div>' + row('Sun', True, '9:00 am', '5:00 pm') + row('Mon', True, '9:00 am', '5:00 pm') + row('Tue', True, '9:00 am', '5:00 pm')
            + row('Wed', True, '9:00 am', '1:00 pm') + row('Thu', True, '9:00 am', '5:00 pm') + row('Fri', True, '9:00 am', '5:00 pm') + row('Sat', False, '', '') + '</div>'
            + fld('Break', f'<div style="display: flex; gap: 8px; align-items: center">{inp("1:00 pm", w="110px")}<span>to</span>{inp("1:30 pm", w="110px")}<span style="color: var(--text2)">no bookings</span></div>')
            + note(f'{svg("check", 16, 2)}<span>No booked patient falls outside the new hours.</span>'))


def s_pattern():
    foot = btn('Cancel', 'plain') + '<span style="flex: 1 1 auto"></span>' + btn('Save weekly pattern', 'primary')
    return tb(f'{T} · Schedule · Manager · Edit weekly pattern · P3 · new', MG, sched_inner(MG),
              cover=sheet('Weekly hours · Dr. Ritu Joshi', 'Lalitpur. Used by the calendar and the booking agent.', pattern_body(), foot, 640), h=1000, minh=1080)


def oneoff_body():
    clash = ''.join(f'<div style="display: flex; gap: 12px; padding: 8px 0; border-top: 1px solid var(--line); align-items: center"><span style="flex: 0 0 90px; color: var(--text2)">{t}</span><span style="flex: 1 1 auto">{p}</span>{sel(w, "200px")}</div>'
                    for t, p, w in [('3:00 pm', 'Laxmi Ghimire · Filling (36)', 'Move to Dr. Ritu Joshi, 3:00'), ('4:15 pm', 'Kiran Basnet · Check-up', 'Ask the patient to pick a time')])
    return (fld('Who', sel('Dr. Bishal Karki')) + fld('Day', inp('Thu 26 Nov 2026', w='220px'))
            + fld('Change', f'<div style="display: flex; gap: 8px; flex-wrap: wrap">{seg2(["Different hours", "Day off", "Extra day", "Other branch"], "Different hours")}</div>')
            + f'<div style="display: flex; gap: 8px; align-items: center">{inp("10:00 am", w="110px")}<span>to</span>{inp("2:00 pm", w="110px")}</div>'
            + fld('Reason', inp('Family function in the afternoon'), 'Only managers and the owner see this.')
            + f'<div><div style="font-weight: 600">2 bookings fall outside the new hours</div>{clash}</div>'
            + note(f'{chip("Follow-up agent", "agent")}<span>Will message Kiran Basnet with 3 open times and book the one he picks. Laxmi Ghimire gets a short note about her new practitioner.</span>', 'agent'))


def s_oneoff():
    foot = btn('Cancel', 'plain') + '<span style="flex: 1 1 auto"></span>' + btn('Save and move 2 bookings', 'primary')
    return tb(f'{T} · Schedule · Manager · Change one day (bookings clash) · P3 · new', MG, sched_inner(MG),
              cover=sheet('Change one day', 'Lalitpur. The weekly pattern stays as it is.', oneoff_body(), foot, 620), h=1000, minh=1120)


def s_practitioner():
    rows = [SCHED[0]]
    g = box('', f'<div style="display: flex; gap: 8px; align-items: center">{iconbtn("left", "Previous week")}{iconbtn("chev", "Next week")}<span style="font-weight: 600">22 – 28 Nov 2026</span><span style="flex: 1 1 auto"></span>{btn("Ask for a change", "neutral", 36)}</div>'
            + sched_grid(rows, cover_row=False) + f'<div style="color: var(--text2); font-size: 12px">Your manager sets your hours. Ask for a change and Suresh Bhandari gets it on his Home.</div>', pad='16px 20px')
    nxt = box('Next 4 weeks', ''.join(f'<div style="display: flex; gap: 12px; padding: 8px 0; border-top: 1px solid var(--line)"><span style="flex: 0 0 160px">{a}</span><span style="flex: 1 1 auto; color: var(--text2)">{b}</span>{c}</div>'
                                      for a, b, c in [('Thu 3 Dec', 'Lalitpur 9:00 am – 1:00 pm', chip('Changed')), ('Mon 14 – Tue 15 Dec', 'Annual leave', chip('Approved', 'green')), ('Sat 19 Dec', 'Lalitpur 10:00 am – 2:00 pm · extra day', chip('Changed'))]))
    inner = head('My work', 'Dr. Ritu Joshi · Lalitpur', btn('Request leave', 'primary', 36, 'plus')) + ptabs('Schedule', ['Overview', 'Schedule', 'Leave', 'Attendance', 'Pay', 'Performance']) + g + nxt
    return tb(f'{T} · My work · Practitioner · Schedule · P3 · new', PR, inner, h=900)


# ---------------------------------------------------------------- Leave

def req_row(ini, name, what, when, days, impact, sel_=False, status=None):
    bg = 'background: rgba(0,0,0,0.03); ' if sel_ else ''
    act = status or (btn('Decline', 'neutral', 32) + btn('Approve', 'primary', 32))
    return (f'<div style="{bg}display: flex; gap: 14px; align-items: center; padding: 12px; border-top: 1px solid var(--line)">{avatar(ini, 32)}'
            f'<div style="flex: 1 1 auto; min-width: 0"><div style="font-weight: 600">{name} · {what}</div><div style="color: var(--text2)">{when} · {days}</div>'
            f'<div style="font-size: 12px; margin-top: 2px">{impact}</div></div><div style="display: flex; gap: 8px">{act}</div></div>')


def leave_inner(role=MG):
    pend = box('Waiting for you', req_row('KL', 'Kabita Lama', 'Annual leave', 'Mon 7 – Wed 9 Dec', '3 days · 9 of 18 left after', f'{chip("5 patients booked", "yellow")} <span style="color: var(--text2)">Dr. Ritu Joshi can take 4 of them</span>', True)
               + req_row('AK', 'Anita Karki', 'Sick leave', 'Today, from 2:00 pm', 'half day · asked 10:40 am', f'<span style="color: var(--text2)">Sarita Maharjan is off today. Front desk would be empty 2–5 pm.</span>'), chip('2', 'yellow'), pad='16px 8px 8px')
    up = box('Coming up', ''.join(req_row(*r) for r in [
        ('RJ', 'Dr. Ritu Joshi', 'Annual leave', 'Mon 14 – Tue 15 Dec', '2 days', '<span style="color: var(--text2)">Approved by Suresh Bhandari · 3 patients moved</span>', False, chip('Approved', 'green')),
        ('BK', 'Dr. Bishal Karki', 'Sick leave', 'Today', '1 day', '<span style="color: var(--text2)">Marked by Suresh Bhandari at 8:05 am · 4 patients moved</span>', False, chip('Today', 'yellow')),
        ('SM', 'Sarita Maharjan', 'Unpaid leave', 'Sun 20 – Mon 21 Dec', '2 days · Tihar travel', '<span style="color: var(--text2)">Approved by Suresh Bhandari</span>', False, chip('Approved', 'green'))]), pad='16px 8px 8px')
    bal_rows = ''.join(f'<tr style="border-top: 1px solid var(--line)">{td(f"<span style=font-weight:600>{n}</span>")}{td(a, right=True)}{td(s, right=True)}{td(u, right=True)}</tr>'
                       for n, a, s, u in [('Dr. Ritu Joshi', '12 of 18', '10 of 12', '0'), ('Dr. Bishal Karki', '14 of 18', '8 of 12', '0'), ('Kabita Lama', '12 of 18', '12 of 12', '0'),
                                          ('Anita Karki', '9 of 18', '11 of 12', '1'), ('Sarita Maharjan', '15 of 18', '12 of 12', '2'), ('Ramesh Thapa', '18 of 18', '12 of 12', '0')])
    bal = box('Balances, 2083/84', f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{th("Person")}{th("Annual left", True)}{th("Sick left", True)}{th("Unpaid taken", True)}</tr></thead><tbody>{bal_rows}</tbody></table>'
              f'<div style="color: var(--text2); font-size: 12px">The year runs from 1 Shrawan. 18 annual and 12 sick days a year, set in Settings › Team rules.</div>',
              btn('Export', 'neutral', 32, 'download'))
    return (head(T, 'Lalitpur · leave requests and balances', btn('Add leave for someone', 'neutral', 36, 'plus')) + tabs_bar('Leave', role)
            + f'<div style="display: grid; grid-template-columns: 1fr 440px; gap: 24px; align-items: start"><div style="display: flex; flex-direction: column; gap: 24px">{pend}{up}</div>{bal}</div>')


def l_manager():
    return tb(f'{T} · Leave · Manager · Requests · P3 · new', MG, leave_inner(MG), h=1000)


def approve_body():
    rows = ''.join(f'<div style="display: flex; gap: 12px; padding: 8px 0; border-top: 1px solid var(--line); align-items: center"><span style="flex: 0 0 120px; color: var(--text2)">{d}</span><span style="flex: 1 1 auto">{p}</span>{sel(w, "230px")}</div>'
                   for d, p, w in [('Mon 7 Dec, 10:00', 'Nisha Rai · Scaling', 'Dr. Ritu Joshi, same time'), ('Mon 7 Dec, 2:00', 'Pooja Shrestha · Scaling', 'Dr. Ritu Joshi, same time'),
                                   ('Tue 8 Dec, 11:00', 'Ramesh Maharjan · Polishing', 'Dr. Ritu Joshi, 11:30'), ('Tue 8 Dec, 3:00', 'Gita Tamang · Scaling', 'Dr. Ritu Joshi, same time'),
                                   ('Wed 9 Dec, 10:30', 'Hari Bahadur Gurung · Scaling', 'Ask the patient to pick a time')])
    return (f'<p style="margin: 0">Annual leave, <b>Mon 7 – Wed 9 Dec</b> (3 days). She will have 9 of 18 days left. Her note: “Sister\'s wedding in Pokhara.”</p>'
            f'<div><div style="font-weight: 600">5 patients are booked with her</div>{rows}</div>'
            + note(f'{chip("Follow-up agent", "agent")}<span>Tells the 4 moved patients who will see them, and sends Hari Bahadur Gurung 3 open times. You see the replies in the Inbox.</span>', 'agent')
            + note(f'{svg("check", 16, 2)}<span>Her calendar is blocked for the 3 days as soon as you approve. Nobody can book her then.</span>'))


def l_approve():
    return tb(f'{T} · Leave · Manager · Approve (bookings to move) · P3 · new', MG, leave_inner(MG),
              cover=dialog('Approve leave for Kabita Lama', approve_body(), btn('Decline', 'neutral') + btn('Approve and move 5 bookings', 'primary'), 680), h=1000, minh=1040)


def l_decline():
    body = (fld('Tell Anita why', f'<div style="min-height: 72px; box-sizing: border-box; padding: 10px 12px; border-radius: 10px; border: 2px solid #1b1b1b">Sarita is off today and nobody else can cover the desk. Can you take tomorrow afternoon instead?</div>', 'She sees this on her phone.')
            + note(f'{svg("alert", 16, 2)}<span>Sick leave is usually approved. If she is unwell, think about closing new bookings for the afternoon instead.</span>', 'yellow'))
    return tb(f'{T} · Leave · Manager · Decline with a reason · P3 · new', MG, leave_inner(MG),
              cover=dialog('Decline Anita Karki\'s request', body, btn('Cancel', 'plain') + btn('Decline', 'primary'), 560), h=1000)


def l_empty():
    pend = box('Waiting for you', centre('check', 'green', 'No requests waiting', 'When someone asks for leave on their phone, it shows here and on your Home.'), pad='16px 8px 8px')
    inner = leave_inner(MG)
    inner = re.sub(r'<section[^>]*><div[^>]*><h2[^>]*>Waiting for you</h2>.*?</section>', pend, inner, count=1, flags=re.S)
    return tb(f'{T} · Leave · Manager · Nothing waiting · P3 · new', MG, inner.replace('>2</span></a>', '></span></a>'), h=1000, badge=6)


def l_request_desktop():
    body = (fld('Kind', seg2(['Annual', 'Sick', 'Unpaid', 'Other'], 'Annual'))
            + f2(fld('From', inp('Mon 14 Dec 2026')), fld('To', inp('Tue 15 Dec 2026')))
            + fld('Part of a day', seg2(['Full days', 'Morning', 'Afternoon'], 'Full days'))
            + fld('Note for your manager', inp('Brother\'s Bratabandha in Bhaktapur'))
            + note(f'{svg("check", 16, 2)}<span>2 days. You will have <b>10 of 18</b> annual days left. 3 patients are booked with you then; Suresh Bhandari moves them when he approves.</span>'))
    return tb(f'{T} · My work · Practitioner · Request leave · P3 · new', PR, person(PR, self_view=True),
              cover=dialog('Request leave', body, btn('Cancel', 'plain') + btn('Send request', 'primary'), 560), h=1080)


# ---------------------------------------------------------------- Attendance

def att_today_inner():
    def r(ini, name, shift_, inn, out, st, tone, act=''):
        return (f'<tr style="border-top: 1px solid var(--line)">{td(f"<div style=display:flex;gap:10px;align-items:center>{avatar(ini, 28)}<span style=font-weight:600>{name}</span></div>")}'
                f'{td(shift_, muted=True)}{td(inn)}{td(out)}{td(chip(st, tone) if tone else st)}{td(act, right=True)}</tr>')
    rows = (r('RJ', 'Dr. Ritu Joshi', '9:00 am – 5:00 pm', '8:52 am · desk PIN', '—', 'In', 'green')
            + r('KL', 'Kabita Lama', '10:00 am – 6:00 pm', '10:14 am · phone', '—', 'Late 14 min', 'yellow', btn('Add note', 'plain', 28))
            + r('SB', 'Suresh Bhandari', '9:00 am – 6:00 pm', '8:47 am · phone', '—', 'In', 'green')
            + r('AK', 'Anita Karki', '8:30 am – 5:00 pm', '8:26 am · desk PIN', '—', 'In', 'green')
            + r('RT', 'Ramesh Thapa', '9:00 am – 5:00 pm', '9:01 am · marked by Suresh', '—', 'In', 'green')
            + r('BK', 'Dr. Bishal Karki', '10:00 am – 6:00 pm', '—', '—', 'Sick leave', 'yellow')
            + r('SM', 'Sarita Maharjan', 'Day off', '—', '—', '<span style="color: var(--text2)">Day off</span>', '')
            + r('AS', 'Dr. Anil Sharma', 'At Baneshwor', '9:20 am · Baneshwor', '—', '<span style="color: var(--text2)">Other branch</span>', ''))
    tbl = (f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{th("Person", w="240px")}{th("Shift")}{th("Checked in")}{th("Checked out")}{th("Status")}{th("", True)}</tr></thead><tbody>{rows}</tbody></table>')
    tool = f'<div style="display: flex; gap: 8px; align-items: center; padding: 0 12px">{iconbtn("left", "Previous day")}{iconbtn("chev", "Next day")}<span style="font-weight: 600">Today, Tue 24 Nov · 9 Mangsir</span><span style="flex: 1 1 auto"></span>{seg2(["Day", "Month"], "Day")}{btn("Mark someone", "neutral", 36)}</div>'
    how = f'<div style="padding: 8px 12px 0; border-top: 1px solid var(--line); color: var(--text2); font-size: 12px">People check in with their PIN at the desk or on their phone at the branch. Late means more than 10 minutes after the shift starts (Settings › Team rules).</div>'
    return head(T, 'Lalitpur · who is in today', btn('Export', 'neutral', 36, 'download')) + tabs_bar('Attendance', MG) + box('', tool + tbl + how, pad='16px 8px 12px', gap=10)


def t_today():
    return tb(f'{T} · Attendance · Manager · Today · P3 · new', MG, att_today_inner(), h=900)


def t_month():
    names = [('RJ', 'Dr. Ritu Joshi'), ('BK', 'Dr. Bishal Karki'), ('KL', 'Kabita Lama'), ('SB', 'Suresh Bhandari'), ('AK', 'Anita Karki'), ('SM', 'Sarita Maharjan'), ('RT', 'Ramesh Thapa')]
    import random
    random.seed(7)
    days = list(range(1, 31))
    cells_head = '<div></div>' + ''.join(f'<div style="text-align: center; font-size: 11px; color: var(--text2); {"font-weight: 700; color: var(--text)" if d == 9 else ""}">{d}</div>' for d in days)
    rows = [cells_head]
    for ini, n in names:
        rows.append(f'<div style="display: flex; gap: 8px; align-items: center; white-space: nowrap">{avatar(ini, 24)}<span style="font-size: 13px; font-weight: 600">{n}</span></div>')
        for d in days:
            if d > 9:
                c, t = '', 'transparent'
            elif (d % 7) == 0:
                c, t = '·', 'transparent'
            else:
                x = random.random()
                c, t = ('P', '#bce0bb') if x > 0.12 else (('L', '#fae19e') if x > 0.05 else ('A', '#ffc4be'))
                if n == 'Dr. Bishal Karki' and d == 9:
                    c, t = 'S', '#fae19e'
                if n == 'Kabita Lama' and d == 9:
                    c, t = 'P', '#fae19e'
            rows.append(f'<div style="height: 24px; border-radius: 4px; background: {t}; font-size: 11px; font-weight: 600; display: flex; align-items: center; justify-content: center">{c}</div>')
    grid = f'<div style="display: grid; grid-template-columns: 190px repeat(30, 1fr); gap: 3px; align-items: center">{"".join(rows)}</div>'
    legend = '<div style="display: flex; gap: 14px; font-size: 12px; color: var(--text2)">P present · L late or leave · S sick · A absent · · day off. Mangsir 2083 so far: 9 working days.</div>'
    tool = f'<div style="display: flex; gap: 8px; align-items: center">{iconbtn("left", "Previous month")}{iconbtn("chev", "Next month")}<span style="font-weight: 600">Mangsir 2083 · 16 Nov – 15 Dec 2026</span><span style="flex: 1 1 auto"></span>{seg2(["Day", "Month"], "Month")}</div>'
    inner = head(T, 'Lalitpur · attendance by month', btn('Export', 'neutral', 36, 'download')) + tabs_bar('Attendance', MG) + box('', tool + grid + legend, pad='16px 20px')
    return tb(f'{T} · Attendance · Manager · Month · P3 · new', MG, inner, h=800)


# ---------------------------------------------------------------- Payroll (owner only)

PAY = [('Dr. Ritu Joshi', 'Dentist', '95,000', '17,450', '0', '1,12,450'), ('Dr. Bishal Karki', 'Dentist', '90,000', '14,200', '0', '1,04,200'),
       ('Kabita Lama', 'Hygienist', '45,000', '3,600', '0', '48,600'), ('Suresh Bhandari', 'Manager', '60,000', '—', '0', '60,000'),
       ('Anita Karki', 'Front desk', '32,000', '—', '1,067', '30,933'), ('Sarita Maharjan', 'Front desk', '30,000', '—', '2,000', '28,000'),
       ('Ramesh Thapa', 'Assistant', '25,000', '—', '0', '25,000'), ('Dr. Pratik Shrestha', 'Visiting', '—', '22,500', '0', '22,500')]


def pay_table(final=False):
    rows = ''.join(f'<tr style="border-top: 1px solid var(--line)">{td(f"<span style=font-weight:600>{n}</span><div style=color:var(--text2);font-size:12px>{t}</div>")}'
                   f'{td(s, True)}{td(c, True)}{td(d, True)}{td(f"<b>{net}</b>", True)}{td(chip("Sent", "green") if final else "<a href=#>Details</a>", True)}</tr>' for n, t, s, c, d, net in PAY)
    tot = f'<tr style="border-top: 2px solid #1b1b1b">{td("<b>Total, 8 people</b>")}{td("3,77,000", True)}{td("57,750", True)}{td("3,067", True)}{td("<b>NPR 4,31,683</b>", True)}{td("")}</tr>'
    return (f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{th("Person", w="260px")}{th("Salary", True)}{th("Commission", True)}{th("Attendance deduction", True)}{th("Net pay, NPR", True)}{th("Payslip", True)}</tr></thead>'
            f'<tbody>{rows}{tot}</tbody></table>')


def pay_inner(final=False):
    state = chip('Finalised by Dr. Anil Sharma, 1 Mangsir', 'green') if final else chip('Draft', 'yellow')
    acts = (btn('Export for bank', 'neutral', 32, 'download') if final else btn('Recalculate', 'neutral', 32) + btn('Finalise and send payslips', 'primary', 32))
    tool = f'<div style="display: flex; gap: 8px; align-items: center; padding: 0 12px">{dd("Kartik 2083")}{dd("Lalitpur")}{state}<span style="flex: 1 1 auto"></span>{acts}</div>'
    later = note(f'{svg("doc", 16, 2)}<span>SSF contributions and income tax (TDS) are not calculated yet. Payslips show gross pay and deductions only; your accountant handles SSF and TDS for now.</span>')
    hint = ('' if final else note(f'{svg("alert", 16, 2)}<span>Commission counts paid, completed treatments in Kartik (17 Oct – 15 Nov). 2 treatments are still unpaid and are not counted: <a href="#">see them</a>.</span>', 'yellow'))
    return head(T, 'Owner only · pay for Kartik 2083', '') + tabs_bar('Payroll', OW) + hint + box('', tool + pay_table(final), pad='16px 8px 12px', gap=10) + later


def y_draft():
    return tb(f'{T} · Payroll · Owner · Draft run · P3 · changes', OW, pay_inner(False), h=1000)


def y_final():
    return tb(f'{T} · Payroll · Owner · Finalised, payslips sent · P3 · changes', OW, pay_inner(True), h=960)


def payslip():
    rows = ''.join(f'<div style="display: flex; padding: 8px 0; border-top: 1px solid var(--line)"><span style="flex: 1 1 auto">{a}</span><span style="font-variant-numeric: tabular-nums">{b}</span></div>'
                   for a, b in [('Monthly salary', 'NPR 95,000'), ('Commission · 10% of NPR 1,74,500 in paid treatments (41)', 'NPR 17,450'), ('Attendance deduction · 0 unpaid days', 'NPR 0')])
    tot = '<div style="display: flex; padding: 10px 0; border-top: 2px solid #1b1b1b; font-weight: 700"><span style="flex: 1 1 auto">Net pay</span><span>NPR 1,12,450</span></div>'
    att = '<div style="color: var(--text2); font-size: 12px">Kartik 2083: 26 days present, 1 late, 0 absent, 0 leave. SSF and TDS are not on this payslip; ask the clinic\'s accountant.</div>'
    slip = (f'<div style="width: 620px; margin: 0 auto; padding: 32px; border-radius: 12px; background: var(--card); border: 1px solid var(--line); display: flex; flex-direction: column; gap: 12px">'
            f'<div style="display: flex"><div style="flex: 1 1 auto"><div style="font-weight: 700; font-size: 18px">Bright Smile Dental · Lalitpur</div><div style="color: var(--text2)">Payslip · Kartik 2083 (17 Oct – 15 Nov 2026)</div></div>{chip("Final", "green")}</div>'
            f'<div style="display: flex; gap: 24px"><div><div style="color: var(--text2); font-size: 12px">Name</div><div style="font-weight: 600">Dr. Ritu Joshi</div></div><div><div style="color: var(--text2); font-size: 12px">Role</div><div>Dentist</div></div>'
            f'<div><div style="color: var(--text2); font-size: 12px">Paid on</div><div>1 Mangsir 2083</div></div></div>{rows}{tot}{att}</div>')
    inner = head('My work', 'Dr. Ritu Joshi · Lalitpur', btn('Download PDF', 'neutral', 36, 'download')) + ptabs('Pay', ['Overview', 'Schedule', 'Leave', 'Attendance', 'Pay', 'Performance']) + slip
    return tb(f'{T} · My work · Practitioner · Payslip · P3 · new', PR, inner, h=900)


BOARDS = [
    ('TeamPeopleManager', '', p_manager), ('TeamPeopleOwnerAll', '', p_owner), ('TeamPeopleLoading', '', p_loading), ('TeamPeopleError', '', p_error),
    ('TeamPeopleEmpty', '', p_empty), ('TeamPeopleReadOnly', '', p_readonly), ('TeamFrontDeskLink', '', r_frontdesk_nolink),
    ('TeamPersonOwner', '', r_owner), ('TeamPersonManager', '', r_manager), ('TeamPersonReadOnly', '', r_readonly), ('TeamMyWork', '', r_self),
    ('TeamAdd', '', a_add), ('TeamInvited', '', a_invited), ('TeamAccess', '', a_access), ('TeamDeactivate', '', a_deactivate), ('TeamPin', '', a_pin),
    ('TeamSchedWeek', '', s_week), ('TeamSchedPattern', '', s_pattern), ('TeamSchedOneOff', '', s_oneoff), ('TeamSchedMine', '', s_practitioner),
    ('TeamLeave', '', l_manager), ('TeamLeaveApprove', '', l_approve), ('TeamLeaveDecline', '', l_decline), ('TeamLeaveEmpty', '', l_empty), ('TeamLeaveRequest', '', l_request_desktop),
    ('TeamAttToday', '', t_today), ('TeamAttMonth', '', t_month),
    ('TeamPayDraft', '', y_draft), ('TeamPayFinal', '', y_final), ('TeamPayslip', '', payslip),
]

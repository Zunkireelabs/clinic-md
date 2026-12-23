# Patients (/:org/patients): the patient list, duplicates, and the patient forms (new, edit, alert, family, send a form,
# archive, erase). The record and its tabs are in precord.py; phone boards in phone_patients.py.
# Today: a CRM list with segments (All, Today, Upcoming, Owes money, Lapsed, New), search, filters (dentist, treatment, last visit,
# tier), sort, columns, CSV, a preview panel with up/down keys, and duplicates with merge. Nothing there is lost.
# Added (Sadin, 2026-11-22): one record across branches with a branch filter; P-number and old file number, both searchable;
# families sharing one phone; medical alerts that anyone adds and a practitioner confirms; a Needs attention view (alerts to
# confirm, forms due before a visit); bulk service notices for managers and owners with a skipped list; archive and owner erase.
import re
from kit import *
from agents import (FD, PR, MG, OW, RO, page, box, side_card, kv2, centre, dialog, field, inputbox, radio, switch, skel_rows)
from cal import dd

ICON.update({
    'plus': 'M12 5v14M5 12h14', 'family': 'M8 11a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM16 11a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM2 20c0-3 2.7-5 6-5s6 2 6 5M14 15.2c.6-.1 1.3-.2 2-.2 3.3 0 6 2 6 5',
    'upload': 'M12 16V4M7 9l5-5 5 5M4 20h16', 'download': 'M12 4v12M7 11l5 5 5-5M4 20h16', 'cols': 'M4 5h4v14H4zM10 5h4v14h-4zM16 5h4v14h-4z',
    'merge': 'M6 3v6a6 6 0 0 0 6 6h0a6 6 0 0 1 6 6M18 3v6', 'archive': 'M3 5h18v4H3zM5 9v11h14V9M10 13h4', 'send': 'M4 12l16-8-6 16-3-7z',
    'chev': 'M9 6l6 6-6 6', 'up': 'M6 15l6-6 6 6', 'file': 'M6 3h9l4 4v14H6zM14 3v5h5', 'tablet': 'M6 3h12v18H6zM11 18h2',
    'heart': 'M12 20s-7-4.4-7-10a4 4 0 0 1 7-2.6A4 4 0 0 1 19 10c0 5.6-7 10-7 10z', 'trash': 'M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13',
})

# ---------------------------------------------------------------- shared data

# Suman Khadka: the same patient as on the Calendar and Consultation boards. "Now" is Tue 24 Nov, 11:20 am, Lalitpur.
SUMAN = {'name': 'Suman Khadka', 'ini': 'SK', 'pno': 'P-01287', 'old': '2079/412', 'age': 41, 'sex': 'Male', 'phone': '98510 23456'}

# (ini, name, pno, age sex, family, phone, next, last, practitioner, balance, alerts[(text, tone)], branch)
ROWS = [
    ('SK', 'Suman Khadka', 'P-01287', '41 · M', 'Khadka family', '98510 23456', ('Today, 12:15 pm', True), '3 Nov', 'Dr. Ritu Joshi', 'NPR 1,500', [('Allergy: penicillin', 'red'), ('1 to confirm', 'gray')], 'Lalitpur'),
    ('GT', 'Gita Tamang', 'P-01302', '34 · F', '', '98412 77810', ('Today, 2:00 pm', True), '18 Sep', 'Dr. Ritu Joshi', '', [('Pregnant', 'yellow')], 'Lalitpur'),
    ('HB', 'Hari Bahadur Gurung', 'P-00418', '67 · M', '', '98030 55120', ('Today, 3:30 pm', True), '2 Nov', 'Dr. Anil Sharma', '', [('Blood thinners', 'red'), ('Diabetic', 'yellow')], 'Lalitpur'),
    ('PS', 'Pooja Shrestha', 'P-01244', '28 · F', '', '98510 99341', ('Thu 26 Nov, 10:00 am', False), '14 Aug', 'Dr. Bishal Karki', '', [], 'Lalitpur'),
    ('RM', 'Ramesh Maharjan', 'P-00872', '52 · M', 'Maharjan family', '98411 20087', ('Mon 30 Nov, 4:00 pm', False), '21 Oct', 'Dr. Ritu Joshi', 'NPR 6,200', [], 'Lalitpur'),
    ('AK', 'Anjali Karki', 'P-01311', '23 · F', '', '98612 44102', ('', False), '19 Nov', 'Kabita Lama', '', [], 'Lalitpur'),
    ('BT', 'Bimala Thapa Magar', 'P-00655', '45 · F', '', '98510 31876', ('', False), '2 May', 'Dr. Anil Sharma', '', [('Allergy: latex', 'red')], 'Lalitpur'),
    ('KB', 'Kiran Basnet', 'P-01190', '31 · M', '', '98232 60714', ('Fri 4 Dec, 11:30 am', False), '24 Nov', 'Dr. Ritu Joshi', '', [], 'Lalitpur'),
    ('SM', 'Sanjay Manandhar', 'P-00933', '39 · M', '', '98010 72265', ('', False), '11 Mar', 'Dr. Bishal Karki', 'NPR 2,000', [], 'Lalitpur'),
    ('NR', 'Nisha Rai', 'P-01276', '26 · F', '', '98140 50938', ('Tue 1 Dec, 9:00 am', False), '30 Oct', 'Kabita Lama', '', [], 'Lalitpur'),
    ('DP', 'Dipendra Prasad Adhikari', 'P-00297', '58 · M', 'Adhikari family', '98510 12090', ('', False), '7 Jan', 'Dr. Anil Sharma', '', [('Heart condition', 'yellow')], 'Lalitpur'),
    ('LG', 'Laxmi Ghimire', 'P-01318', '19 · F', '', '98451 83372', ('Wed 25 Nov, 1:30 pm', False), '—', '—', '', [], 'Lalitpur'),
]

VIEWS = [('All', '1,016'), ('Today', '18'), ('Upcoming', '64'), ('Needs attention', '7'), ('Owes money', '23'), ('Lapsed 6+ months', '212'), ('New this month', '31')]


def th(c, right=False, w=''):
    ws = f'width: {w}; ' if w else ''
    return f'<th scope="col" style="{ws}text-align: {"right" if right else "left"}; padding: 8px 12px; font-size: 12px; font-weight: 600; color: var(--text2); white-space: nowrap">{c}</th>'


def td(v, right=False, muted=False, nowrap=True, extra=''):
    return (f'<td style="padding: 10px 12px; vertical-align: middle; text-align: {"right" if right else "left"}; {"color: var(--text2); " if muted else ""}'
            f'{"white-space: nowrap; " if nowrap else ""}font-variant-numeric: tabular-nums{extra}">{v}</td>')


def checkbox(on=False, label='Select', mixed=False):
    inner = svg('check', 12, 3, '#ffffff') if on else ('<span style="width: 8px; height: 2px; background: #ffffff"></span>' if mixed else '')
    bg = '#1b1b1b' if on or mixed else 'var(--card)'
    bd = '#1b1b1b' if on or mixed else '#6a6a6a'
    return (f'<span role="checkbox" aria-checked="{"mixed" if mixed else ("true" if on else "false")}" aria-label="{label}" tabindex="0" style="width: 18px; height: 18px; box-sizing: border-box; border-radius: 5px; '
            f'border: 2px solid {bd}; background: {bg}; display: inline-flex; align-items: center; justify-content: center; vertical-align: middle">{inner}</span>')


def fam(label):
    return (f'<span title="{label}" style="display: inline-flex; align-items: center; gap: 4px; color: var(--text2); font-size: 12px">{svg("family", 14, 1.8)}{label}</span>') if label else ''


def name_cell(r, link=True):
    ini, name, pno, agesex, family = r[0], r[1], r[2], r[3], r[4]
    sub = f'{pno} · {agesex}' + (f' · {fam(family)}' if family else '')
    n = f'<a href="#" style="font-weight: 600; text-decoration: none">{name}</a>' if link else f'<span style="font-weight: 600">{name}</span>'
    return (f'<div style="display: flex; align-items: center; gap: 10px; min-width: 0">{avatar(ini, 32)}<div style="min-width: 0">{n}'
            f'<div style="color: var(--text2); font-size: 12px; white-space: nowrap">{sub}</div></div></div>')


def search(ph='Search name, phone, P-number or old file number', value='', w='360px'):
    txt = f'<span style="color: var(--text)">{value}</span>' if value else ph
    return (f'<label style="flex: 0 0 {w}; display: flex; align-items: center; gap: 8px; height: 36px; box-sizing: border-box; padding: 0 12px; border-radius: 10px; '
            f'border: 1px solid {"#1b1b1b" if value else "rgba(0,0,0,0.16)"}; background: var(--card); color: #6a6a6a">{svg("search", 16, 1.8)}<span style="flex: 1 1 auto; white-space: nowrap; overflow: hidden">{txt}</span>'
            + (f'<span aria-label="Clear search" style="display: inline-flex">{svg("x", 14, 2)}</span>' if value else '<span style="font-size: 12px; color: var(--text2)">/</span>') + '</label>')


def views(sel='All', counts=True, dup='4'):
    out = []
    for v, n in VIEWS:
        on = v == sel
        c = f' <span style="color: var(--text2); font-weight: 500; font-variant-numeric: tabular-nums">{n}</span>' if counts else ''
        out.append(f'<a href="#" role="tab" aria-selected="{"true" if on else "false"}" style="flex: 0 0 auto; height: 40px; display: inline-flex; align-items: center; gap: 6px; text-decoration: none; white-space: nowrap; '
                   f'font-weight: {600 if on else 500}; color: {"var(--text)" if on else "var(--text2)"}; border-bottom: 2px solid {"#1b1b1b" if on else "transparent"}">{v}{c}</a>')
    d = (f'<a href="#" role="tab" aria-selected="{"true" if sel == "Duplicates" else "false"}" style="flex: 0 0 auto; margin-left: auto; height: 40px; display: inline-flex; align-items: center; gap: 6px; text-decoration: none; white-space: nowrap; '
         f'font-weight: {600 if sel == "Duplicates" else 500}; color: {"var(--text)" if sel == "Duplicates" else "var(--text2)"}; border-bottom: 2px solid {"#1b1b1b" if sel == "Duplicates" else "transparent"}">{svg("merge", 16, 1.8)}Possible duplicates {chip(dup, "yellow") if dup else ""}</a>') if dup is not None else ''
    return f'<nav role="tablist" aria-label="Patient views" style="display: flex; gap: 24px; border-bottom: 1px solid var(--line)">{"".join(out)}{d}</nav>'


def head(sub, right):
    return (f'<div style="display: flex; align-items: center; gap: 12px"><div style="flex: 1 1 auto; min-width: 0"><h1 style="margin: 0; font-size: 24px; font-weight: 600; line-height: 1.25">Patients</h1>'
            f'<div style="color: var(--text2)">{sub}</div></div><div style="display: flex; gap: 8px; align-items: center">{right}</div></div>')


def head_right(role):
    if role == RO:
        return ''
    exp = btn('Export', 'neutral', 36, 'download') if role in (MG, OW) else ''
    imp = btn('Import', 'neutral', 36, 'upload') if role in (MG, OW) else ''
    return imp + exp + btn('New patient', 'primary', 36, 'plus')


def toolbar(role=FD, branch='Lalitpur', value='', extra_filters=True):
    br = dd(f'Branch: {branch}')
    f = br + dd('Practitioner') + dd('Treatment') + dd('Last visit') if extra_filters else br
    return (f'<div style="display: flex; gap: 8px; align-items: center; flex-wrap: wrap">{search(value=value)}{f}<span style="flex: 1 1 auto"></span>'
            f'<span style="color: var(--text2); font-size: 12px">Sort</span>{dd("Next visit")}{iconbtn("cols", "Choose columns", 36)}</div>')


def row_html(r, sel=False, check=None, hover=False, role=FD):
    ini, name, pno, agesex, family, phone, (nxt, today), last, prac, bal, alerts, branch = r
    bg = 'background: var(--neutral); ' if sel else ('background: rgba(0,0,0,0.03); ' if hover else '')
    cb = td(checkbox(check, f'Select {name}'), extra='; width: 18px; padding-right: 0') if check is not None else ''
    n = (f'<span style="display: inline-flex; align-items: center; gap: 6px">{chip("Today", "green") if today else ""}<span>{nxt.replace("Today, ", "") if today else nxt}</span></span>' if nxt else '<span style="color: var(--text2)">—</span>')
    a = ''.join(chip(t, k) for t, k in alerts) or '<span style="color: var(--text2)">—</span>'
    b = chip(bal + ' due', 'yellow') if bal else '<span style="color: var(--text2)">—</span>'
    if role == PR:
        b = ''
    return (f'<tr {"aria-selected=\"true\" " if sel else ""}style="{bg}border-top: 1px solid var(--line)">{cb}<td style="padding: 8px 12px">{name_cell(r)}</td>'
            f'{td(phone, muted=True)}{td(n)}{td(last, muted=True)}{td(prac, muted=True)}'
            + (td(b) if role != PR else '') + f'<td style="padding: 8px 12px"><div style="display: flex; gap: 4px; flex-wrap: wrap">{a}</div></td></tr>')


def table(rows, sel=None, checks=None, role=FD, hover=None):
    cb = th(checkbox(bool(checks and all(checks)), 'Select all', mixed=bool(checks and any(checks) and not all(checks))) if checks else '', w='18px') if checks is not None else ''
    cols = th('Patient') + th('Phone') + th('Next visit') + th('Last visit') + th('Practitioner') + (th('Balance') if role != PR else '') + th('Medical alerts')
    body = ''.join(row_html(r, sel == i, None if checks is None else checks[i], hover == i, role) for i, r in enumerate(rows))
    return f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{cb}{cols}</tr></thead><tbody>{body}</tbody></table>'


def pager(text='1–12 of 1,016 at Lalitpur'):
    return (f'<div style="display: flex; align-items: center; gap: 8px; padding: 8px 12px 0; border-top: 1px solid var(--line)"><span style="color: var(--text2); font-size: 12px; flex: 1 1 auto">{text} · '
            f'Use ↑ ↓ to move, Enter to open</span>{btn("Previous", "neutral", 28, disabled=True)}{btn("Next", "neutral", 28)}</div>')


def list_box(inner, role=FD, value='', branch='Lalitpur'):
    return box('', f'<div style="padding: 0 12px">{toolbar(role, branch, value)}</div>' + inner, pad='16px 8px 12px', gap=10)


def pb(title, role, inner, top='', cover='', h=1000, badge=None, minh=0):
    n = {FD: 6, PR: 2, MG: 6, OW: 9, RO: 0}[role] if badge is None else badge
    html = board(title, role, n, page(inner, top), cover=cover, active='Patients', h=h)
    cur = int(re.search(r'"height":(\d+)', html).group(1))
    if minh > cur:
        html = html.replace(f'height: {cur}px; overflow: hidden', f'height: {minh}px; overflow: hidden').replace(f'"height":{cur}', f'"height":{minh}')
    return html


def toast(text, undo=True):
    u = '<a href="#" style="color: #ffffff; font-weight: 600">Undo</a>' if undo else ''
    return (f'<div role="status" style="position: absolute; left: 50%; bottom: 24px; transform: translateX(-50%); display: flex; align-items: center; gap: 16px; padding: 10px 16px; '
            f'border-radius: 10px; background: #1b1b1b; color: #ffffff; box-shadow: 0 8px 24px rgba(0,0,0,0.18); z-index: 20; white-space: nowrap">{text}{u}</div>')


def zdialog(title, body, actions, width=560):
    return dialog(title, body, actions, width).replace('position: absolute; inset: 0; background: rgba(0,0,0,0.32)', 'position: absolute; inset: 0; z-index: 10; background: rgba(0,0,0,0.32)', 1)


SUB = '1,284 patients across both branches · 1,016 at Lalitpur'

# ---------------------------------------------------------------- list boards

T = 'Patients list'


def fd_normal(sel=None, cover='', hover=None):
    inner = head(SUB, head_right(FD)) + list_box(views() + table(ROWS, sel=sel, hover=hover) + pager())
    return inner


def l_fd():
    return pb(f'{T} · Front desk · Normal · P3 · changes', FD, fd_normal(hover=0))


def preview():
    r = ROWS[0]
    acts = btn('New booking', 'primary', 32, 'plus') + btn('Message', 'neutral', 32) + btn('Collect NPR 1,500', 'neutral', 32)
    alerts = (f'<div style="display: flex; flex-direction: column; gap: 6px"><div style="display: flex; gap: 6px; flex-wrap: wrap">{chip("Allergy: penicillin", "red")}{chip("High BP · 150/95 on 12 Oct", "yellow")}</div>'
              f'<div style="display: flex; gap: 6px; align-items: center; flex-wrap: wrap">{chip("Not confirmed")}<span>Diabetes, from his intake form</span></div></div>')
    nxt = (f'<div style="display: flex; flex-direction: column; gap: 4px"><div style="display: flex; gap: 6px; align-items: center">{chip("Today", "green")}<span style="font-weight: 600">12:15 pm · Extraction, wisdom tooth (18)</span></div>'
           f'<div style="color: var(--text2)">Dr. Ritu Joshi · Chair 2</div><div style="display: flex; gap: 6px; align-items: center; font-size: 12px">{chip("Follow-up agent", "agent")}<span style="color: var(--text2)">Confirmed by WhatsApp reply, yesterday 9:15 am</span></div></div>')
    forms = (f'<div style="display: flex; flex-direction: column; gap: 6px"><div style="display: flex; gap: 8px; align-items: center"><span style="flex: 1 1 auto">Medical history</span>{chip("Filled 20 Nov", "green")}</div>'
             f'<div style="display: flex; gap: 8px; align-items: center"><span style="flex: 1 1 auto">Extraction consent</span>{chip("Not signed", "yellow")}</div>'
             f'<div>{btn("Sign at the desk", "neutral", 28, "tablet")}</div></div>')
    visits = ''.join(f'<div style="display: flex; gap: 12px"><span style="flex: 0 0 52px; color: var(--text2); font-variant-numeric: tabular-nums">{d}</span><span style="flex: 1 1 auto">{t}<span style="display: block; color: var(--text2); font-size: 12px">{p}</span></span></div>'
                     for d, t, p in (('3 Nov', 'X-ray and check-up', 'Dr. Ritu Joshi · Lalitpur'), ('12 Oct', 'Scaling and polishing', 'Kabita Lama · Baneshwor'), ('2 Feb', 'Filling, 26', 'Dr. Ritu Joshi · Lalitpur')))
    panel_html = (f'<aside aria-label="Patient preview" style="position: absolute; top: 0; right: 0; bottom: 0; width: 400px; box-sizing: border-box; background: var(--card); border-left: 1px solid var(--line); '
                  f'box-shadow: -8px 0 32px rgba(0,0,0,0.14); display: flex; flex-direction: column; z-index: 6">'
                  f'<div style="display: flex; gap: 12px; align-items: center; padding: 20px 24px 12px">{avatar("SK", 44)}<div style="flex: 1 1 auto; min-width: 0"><div style="font-size: 17px; font-weight: 700">Suman Khadka</div>'
                  f'<div style="color: var(--text2); font-size: 12px">P-01287 · 41 · Male · 98510 23456 · {fam("Khadka family")}</div></div>'
                  f'{iconbtn("up", "Previous patient")}{iconbtn("down", "Next patient")}{iconbtn("x", "Close")}</div>'
                  f'<div style="padding: 0 24px 16px; display: flex; gap: 8px; flex-wrap: wrap">{acts}</div>'
                  f'<div style="flex: 1 1 auto; overflow: hidden; padding: 16px 24px; border-top: 1px solid var(--line); display: flex; flex-direction: column; gap: 20px">'
                  f'<section style="display: flex; flex-direction: column; gap: 8px"><h3 style="margin: 0; font-size: 14px; font-weight: 600">Medical alerts</h3>{alerts}</section>'
                  f'<section style="display: flex; flex-direction: column; gap: 8px"><h3 style="margin: 0; font-size: 14px; font-weight: 600">Next visit</h3>{nxt}</section>'
                  f'<section style="display: flex; flex-direction: column; gap: 8px"><h3 style="margin: 0; font-size: 14px; font-weight: 600">Forms for today</h3>{forms}</section>'
                  f'<section style="display: flex; flex-direction: column; gap: 8px"><h3 style="margin: 0; font-size: 14px; font-weight: 600">Recent visits <span style="color: var(--text2); font-weight: 500">· 6 in all</span></h3>{visits}</section></div>'
                  f'<div style="padding: 14px 24px; border-top: 1px solid var(--line); display: flex; align-items: center"><a href="#" style="font-weight: 600">Open record</a><span style="margin-left: auto; color: var(--text2); font-size: 12px">Enter opens it · Esc closes</span></div></aside>')
    return panel_html


def l_fd_preview():
    return pb(f'{T} · Front desk · Preview panel · P3 · changes', FD, fd_normal(sel=0), cover=preview())


def l_pr():
    today = [
        ('11:30 am', 'Kiran Basnet', 'Filling, 36', [chip('In chair', 'green')], 'Forms done', ''),
        ('12:15 pm', 'Suman Khadka', 'Extraction, wisdom tooth (18)', [chip('Allergy: penicillin', 'red'), chip('1 alert to confirm')], 'Consent not signed', 'Last note 3 Nov: partly erupted 18, pericoronitis. Plan: extract if symptoms persist.'),
        ('2:00 pm', 'Gita Tamang', 'Check-up', [chip('Pregnant · 24 weeks', 'yellow')], 'Forms done', 'Last note 18 Sep: gingivitis, cleaning advised. No X-rays while pregnant.'),
        ('4:30 pm', 'Anju Lama', 'Root canal, 46 (visit 2 of 3)', [], 'Forms done', 'Last note 17 Nov: canals cleaned and dressed. Plan: obturation.'),
    ]
    cards = ''
    for t, n, tr, al, form, last in today:
        fchip = chip(form, 'yellow') if 'not' in form else chip(form, 'green')
        cards += (f'<a href="#" style="display: flex; gap: 16px; padding: 14px 16px; text-decoration: none; color: var(--text); border-top: 1px solid var(--line)">'
                  f'<span style="flex: 0 0 72px; font-weight: 600; font-variant-numeric: tabular-nums">{t}</span><span style="flex: 1 1 auto; min-width: 0; display: flex; flex-direction: column; gap: 4px">'
                  f'<span><span style="font-weight: 600">{n}</span><span style="color: var(--text2)"> · {tr}</span></span>'
                  + (f'<span style="color: var(--text2)">{last}</span>' if last else '') + f'</span><span style="flex: 0 0 auto; display: flex; gap: 4px; flex-wrap: wrap; justify-content: flex-end; max-width: 300px">{"".join(al)}{fchip}</span></a>')
    t_box = box('My patients today', f'<div style="margin: 0 -20px -16px">{cards}</div>', right=f'<span style="color: var(--text2)">4 left · Chair 2</span>')
    rows = [ROWS[i] for i in (0, 1, 4, 7, 9, 3)]
    lst = (f'<nav role="tablist" aria-label="Patient views" style="display: flex; gap: 24px; border-bottom: 1px solid var(--line)">'
           + ''.join(f'<a href="#" role="tab" aria-selected="{"true" if v == "My patients" else "false"}" style="height: 40px; display: inline-flex; align-items: center; text-decoration: none; font-weight: {600 if v == "My patients" else 500}; color: {"var(--text)" if v == "My patients" else "var(--text2)"}; border-bottom: 2px solid {"#1b1b1b" if v == "My patients" else "transparent"}">{v} <span style="color: var(--text2); font-weight: 500; margin-left: 4px">{n}</span></a>'
                     for v, n in (('My patients', '342'), ('All patients', '1,284'), ('Alerts to confirm', '3'))) + '</nav>')
    inner = (head('Patients you have treated or are booked with. You can open any patient at the clinic.', '') + t_box
             + list_box(lst + table(rows, role=PR) + pager('1–6 of 342 · your patients'), role=PR))
    return pb(f'{T} · Practitioner · My patients · P3 · changes', PR, inner, h=1240)


LAPSED = [
    ('BT', 'Bimala Thapa Magar', 'P-00655', '45 · F', '', '98510 31876', ('', False), '2 May', 'Dr. Anil Sharma', '', [('Allergy: latex', 'red')], 'Lalitpur'),
    ('SM', 'Sanjay Manandhar', 'P-00933', '39 · M', '', '98010 72265', ('', False), '11 Mar', 'Dr. Bishal Karki', 'NPR 2,000', [], 'Lalitpur'),
    ('DP', 'Dipendra Prasad Adhikari', 'P-00297', '58 · M', 'Adhikari family', '98510 12090', ('', False), '7 Jan', 'Dr. Anil Sharma', '', [('Heart condition', 'yellow')], 'Lalitpur'),
    ('MS', 'Manisha Shakya', 'P-00521', '33 · F', '', '98412 90316', ('', False), '22 Apr', 'Dr. Ritu Joshi', '', [], 'Lalitpur'),
    ('BK', 'Bikash KC', 'P-00710', '29 · M', '', '98611 38450', ('', False), '9 Feb', 'Kabita Lama', '', [], 'Lalitpur'),
    ('UP', 'Usha Pandey', 'P-00184', '61 · F', 'Pandey family', '98030 21177', ('', False), '15 Dec 2025', 'Dr. Anil Sharma', '', [('Diabetic', 'yellow')], 'Lalitpur'),
    ('RS', 'Rajan Shrestha', 'P-00402', '47 · M', '', '98510 66204', ('', False), '30 Mar', 'Dr. Bishal Karki', '', [], 'Lalitpur'),
    ('SN', 'Sabina Nepali', 'P-00848', '24 · F', '', '98140 77093', ('', False), '5 May', 'Kabita Lama', '', [], 'Lalitpur'),
    ('PT', 'Prem Tuladhar', 'P-00093', '72 · M', '', '98010 40488', ('', False), '18 Nov 2025', 'Dr. Anil Sharma', '', [('Blood thinners', 'red')], 'Lalitpur'),
    ('AM', 'Asmita Maharjan', 'P-00611', '36 · F', 'Maharjan family', '98411 20087', ('', False), '27 Jan', 'Dr. Ritu Joshi', '', [], 'Lalitpur'),
    ('GB', 'Ganesh Bista', 'P-00356', '54 · M', '', '98232 15530', ('', False), '3 Apr', 'Dr. Bishal Karki', 'NPR 3,500', [], 'Lalitpur'),
    ('KS', 'Kamala Sapkota', 'P-00267', '66 · F', '', '98451 02219', ('', False), '12 Feb', 'Dr. Anil Sharma', '', [], 'Lalitpur'),
]


def l_mg_bulk():
    checks = [True] * 12
    bar = (f'<div style="display: flex; align-items: center; gap: 12px; padding: 8px 12px; margin: 0 12px; border-radius: 10px; background: #1b1b1b; color: #ffffff">'
           f'<span style="font-weight: 600">212 selected</span><span style="opacity: 0.8">· all of “Lapsed 6+ months”</span><span style="flex: 1 1 auto"></span>'
           f'<button type="button" style="height: 32px; padding: 0 12px; border-radius: 10px; border: 0; background: #ffffff; color: #1b1b1b; font-weight: 500; display: inline-flex; align-items: center; gap: 6px">{svg("send", 16, 1.8)}Send a notice</button>'
           f'<button type="button" style="height: 32px; padding: 0 12px; border-radius: 10px; border: 0; background: transparent; color: #ffffff; font-weight: 500">Export</button>'
           f'<button type="button" style="height: 32px; padding: 0 12px; border-radius: 10px; border: 0; background: transparent; color: #ffffff; font-weight: 500">Clear</button></div>')
    rows = LAPSED
    inner = head(SUB, head_right(MG)) + list_box(views('Lapsed 6+ months') + bar + table(rows, checks=checks) + pager('1–12 of 212 lapsed at Lalitpur'))
    tmpl = (f'<div style="padding: 12px 14px; border-radius: 10px; background: var(--body); display: flex; flex-direction: column; gap: 6px">'
            f'<div style="color: var(--text2); font-size: 12px">Preview · in each patient’s language</div>'
            f'<div>Namaste Bimala, Bright Smile Lalitpur is closed on Wednesday 30 December for Tamu Lhosar. We open again on Thursday 31 December at 9:00 am. To book, reply here or call 01-5550123.</div>'
            f'<div style="font-family: \'Noto Sans Devanagari\', sans-serif; line-height: 1.6; color: var(--text2)">नमस्ते बिमला, ब्राइट स्माइल ललितपुर पुस १५ गते तमु ल्होसारका लागि बन्द रहनेछ।</div></div>')
    who = (f'<div style="display: flex; flex-direction: column; gap: 8px">'
           f'<div style="display: flex; gap: 8px"><span style="flex: 1 1 auto">Will receive it</span><span style="font-weight: 600; font-variant-numeric: tabular-nums">198</span></div>'
           f'<div style="display: flex; gap: 8px; color: var(--text2)"><span style="flex: 1 1 auto">WhatsApp 121 · SMS 71 · Email 6</span><span>about NPR 85 for SMS</span></div>'
           f'<div style="display: flex; gap: 8px; padding-top: 8px; border-top: 1px solid var(--line)"><span style="flex: 1 1 auto">Skipped</span><span style="font-weight: 600; font-variant-numeric: tabular-nums">14</span></div>'
           f'<div style="color: var(--text2); display: flex; flex-direction: column; gap: 2px"><span>8 replied STOP</span><span>4 have no phone or email</span><span>2 are in a family whose contact phone already gets this notice</span></div>'
           f'<a href="#" style="font-weight: 500">See who is skipped</a></div>')
    body = (field('Template', inputbox(f'<span style="flex: 1 1 auto">Closed for a holiday</span>{svg("down", 16, 2)}'), 'Service notices only. Offers and news go only to patients who agreed to them.')
            + tmpl + who + small('Sent within opening hours, never 8 pm to 8 am. Each message is logged on the patient’s timeline.'))
    return pb(f'{T} · Manager · Send a notice to selected · P3 · new', MG, inner,
              cover=zdialog('Send a notice to 212 patients', body, btn('Cancel', 'plain') + btn('Send to 198 patients'), 600), h=1000)


def l_empty():
    body = centre('patients', 'gray', 'No patients yet', 'Patients are added when someone books, online or at the desk. If you have a list from your old system or a spreadsheet, import it once and we match it to new bookings.',
                  btn('Import a spreadsheet', 'neutral', 36, 'upload') + btn('New patient', 'primary', 36, 'plus'))
    tip = small('Columns we read: name, phone, email, gender, date of birth (BS or AD), old file number. You check every row before anything is saved.')
    inner = head('Bright Smile · Lalitpur', head_right(OW)) + box('', body + f'<div style="text-align: center">{tip}</div>', pad='48px 20px')
    return pb(f'{T} · Owner · Empty (new clinic) · P3 · changes', OW, inner, h=900, badge=0)


def l_loading():
    row = (f'<div style="display: flex; gap: 16px; align-items: center; padding: 12px; border-top: 1px solid var(--line)">{sk("32px", 32, 9999)}'
           f'<div style="flex: 0 0 220px; display: flex; flex-direction: column; gap: 6px">{sk("70%", 14)}{sk("50%", 12)}</div>{sk("96px", 12)}{sk("120px", 12)}{sk("64px", 12)}{sk("110px", 12)}{sk("72px", 20, 9999)}</div>')
    inner = head(SUB, head_right(FD)) + list_box(views(counts=False, dup=None) + f'<div aria-busy="true" aria-label="Loading patients">{row * 10}</div>')
    return pb(f'{T} · Front desk · Loading · P3 · changes', FD, inner)


def l_error():
    err = centre('alert', 'red', 'The patient list did not load', 'Nothing has changed. You can still open a patient from the calendar or the inbox. Try again in a moment.', btn('Try again', 'neutral'))
    inner = head(SUB, head_right(FD)) + list_box(views(counts=False, dup=None) + err)
    return pb(f'{T} · Front desk · Error · P3 · changes', FD, inner, h=900)


def l_noresults():
    body = centre('search', 'gray', 'No patient called “Sushma Pradhan” at Lalitpur', 'There is one at Baneshwor. Search every branch, or check the spelling.',
                  btn('Search all branches', 'neutral') + btn('New patient', 'plain', 36, 'plus'))
    near = (f'<div style="margin: 0 12px; padding: 12px 14px; border-radius: 10px; border: 1px solid var(--line); display: flex; align-items: center; gap: 12px">{avatar("SP", 32)}'
            f'<div style="flex: 1 1 auto"><div style="font-weight: 600">Sushma Pradhan</div><div style="color: var(--text2); font-size: 12px">P-00761 · 36 · F · last visit 9 Sep at Baneshwor</div></div>{btn("Open record", "neutral", 32)}</div>')
    inner = head(SUB, head_right(FD)) + list_box(views(counts=False, dup=None) + body + near, value='Sushma Pradhan')
    return pb(f'{T} · Front desk · No results (other branch) · P3 · changes', FD, inner, h=900)


def l_attention():
    items = [
        ('Suman Khadka', 'P-01287', 'Today 12:15 pm', 'Alert to confirm: diabetes, from his intake form', 'Practitioner confirms', chip('To confirm')),
        ('Suman Khadka', 'P-01287', 'Today 12:15 pm', 'Extraction consent not signed', 'Sign at the desk before the visit', chip('Not signed', 'yellow')),
        ('Hari Bahadur Gurung', 'P-00418', 'Today 3:30 pm', 'Medical history form is over a year old', 'Ask him to check it at the desk', chip('Out of date', 'yellow')),
        ('Laxmi Ghimire', 'P-01318', 'Wed 25 Nov', 'First visit: medical history not filled', 'Link sent yesterday on SMS, not opened', chip('Not filled', 'yellow')),
        ('Pooja Shrestha', 'P-01244', 'Thu 26 Nov', 'Same phone as Ramesh Maharjan', 'Link as family, or mark as not related', chip('Check')),
        ('Gita Tamang', 'P-01302', 'Today 2:00 pm', 'Alert to confirm: pregnant, 24 weeks', 'Added by Anita Karki from a phone call', chip('To confirm')),
        ('Bimala Thapa Magar', 'P-00655', '—', 'Phone number bounced twice', 'Ask for a new number at the next visit', chip('Failed', 'red')),
    ]
    body = ''.join(f'<tr style="border-top: 1px solid var(--line)"><td style="padding: 10px 12px"><a href="#" style="font-weight: 600; text-decoration: none">{n}</a><div style="color: var(--text2); font-size: 12px">{p}</div></td>'
                   f'{td(w, muted=True)}<td style="padding: 10px 12px">{what}<div style="color: var(--text2); font-size: 12px">{how}</div></td><td style="padding: 10px 12px">{c}</td>'
                   f'<td style="padding: 10px 12px; text-align: right">{btn("Open", "neutral", 28)}</td></tr>' for n, p, w, what, how, c in items)
    tbl = f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{th("Patient")}{th("Next visit")}{th("What needs doing")}{th("State")}{th("")}</tr></thead><tbody>{body}</tbody></table>'
    note = f'<div style="padding: 0 12px">{small("Sorted by the next visit. An item leaves this list when it is done; nothing here is sent to the patient without a person.")}</div>'
    inner = head(SUB, head_right(FD)) + list_box(views('Needs attention') + note + tbl)
    return pb(f'{T} · Front desk · Needs attention · P3 · new', FD, inner, h=900)


def dup_pair(a, b, reason, kind):
    acts = {'family': btn('Link as family', 'primary', 32, 'family') + btn('Merge', 'neutral', 32) + btn('Not related', 'plain', 32),
            'same': btn('Review and merge', 'primary', 32, 'merge') + btn('Not the same person', 'plain', 32)}[kind]
    def side(p):
        n, pno, meta, vis = p
        return (f'<div style="flex: 1 1 0; min-width: 0; padding: 12px 14px; border-radius: 10px; background: var(--body); display: flex; flex-direction: column; gap: 2px">'
                f'<a href="#" style="font-weight: 600; text-decoration: none">{n}</a><span style="color: var(--text2); font-size: 12px">{pno}</span><span>{meta}</span><span style="color: var(--text2); font-size: 12px">{vis}</span></div>')
    return (f'<article style="padding: 16px 20px; border-radius: 12px; border: 1px solid var(--line); background: var(--card); display: flex; flex-direction: column; gap: 12px">'
            f'<div style="display: flex; align-items: center; gap: 8px"><span style="font-weight: 600; flex: 1 1 auto">{reason}</span></div>'
            f'<div style="display: flex; gap: 12px">{side(a)}{side(b)}</div><div style="display: flex; gap: 8px">{acts}</div></article>')


def l_dupes():
    pairs = [
        dup_pair(('Ram Bahadur Thapa', 'P-00512', '98412 33091 · 1 Jan 1971', '9 visits · last 14 Oct'), ('Ram B. Thapa', 'P-01299', '98412 33091 · no date of birth', '1 booking, made online 19 Nov'),
                 'Same phone and a similar name: probably the same person', 'same'),
        dup_pair(('Pooja Shrestha', 'P-01244', '98411 20087 · 28 · F', '3 visits'), ('Ramesh Maharjan', 'P-00872', '98411 20087 · 52 · M', '11 visits'),
                 'Same phone, different names and ages: probably family', 'family'),
        dup_pair(('Anita Gurung', 'P-00988', 'anita.g@gmail.com · 98030 11872', '2 visits'), ('Anita Gurung', 'P-01305', 'anita.g@gmail.com · 98139 40221', '1 visit'),
                 'Same name and email, different phones', 'same'),
    ]
    note = small('Checked every night across both branches. Family members who share a phone are linked, not merged. A merge moves every visit, note, payment and message to one record and is logged; it cannot be undone.')
    inner = head(SUB, head_right(MG)) + box('', views('Duplicates') + f'<div>{note}</div>' + ''.join(pairs), pad='16px 20px', gap=14)
    return pb(f'{T} · Manager · Possible duplicates · P3 · changes', MG, inner, h=1000)


def merge_dialog():
    def frow(label, a, b, pick):
        def cell(v, on):
            return (f'<label style="flex: 1 1 0; min-width: 0; display: flex; align-items: center; gap: 8px; padding: 8px 10px; border-radius: 8px; border: {"2px solid #1b1b1b" if on else "1px solid var(--line)"}">'
                    f'<span style="flex: 0 0 16px; height: 16px; border-radius: 9999px; border: 2px solid {"#1b1b1b" if on else "#6a6a6a"}; box-sizing: border-box; position: relative">{"<span style=\"position: absolute; inset: 3px; border-radius: 9999px; background: #1b1b1b\"></span>" if on else ""}</span>{v}</label>')
        return f'<div style="display: flex; gap: 8px; align-items: center"><span style="flex: 0 0 110px; color: var(--text2)">{label}</span>{cell(a, pick == 0)}{cell(b, pick == 1)}</div>'
    body = (p2('Pick the value to keep where the records differ. Everything else moves to the record you keep.')
            + '<div style="display: flex; gap: 8px"><span style="flex: 0 0 110px"></span><span style="flex: 1 1 0; font-weight: 600">P-00512 (keep)</span><span style="flex: 1 1 0; font-weight: 600">P-01299</span></div>'
            + frow('Name', 'Ram Bahadur Thapa', 'Ram B. Thapa', 0) + frow('Date of birth', '1 Jan 1971', '—', 0) + frow('Email', '—', 'ramthapa71@gmail.com', 1) + frow('Old file number', '2076/118', '—', 0)
            + '<div style="padding: 12px 14px; border-radius: 10px; background: var(--body); display: flex; flex-direction: column; gap: 4px">'
            + '<span style="font-weight: 600">Moves to P-00512</span><span style="color: var(--text2)">1 booking (Thu 26 Nov) · 1 message thread · consent from 19 Nov</span>'
            + '<span style="color: var(--text2)">Alerts from both are kept; none differ.</span></div>'
            + small('P-01299 stops working; links to it open P-00512. Merging cannot be undone. It is logged with your name.'))
    return zdialog('Merge Ram B. Thapa into Ram Bahadur Thapa', body, btn('Cancel', 'plain') + btn('Merge records'), 680)


def l_dupes_inner():
    pairs = [
        dup_pair(('Ram Bahadur Thapa', 'P-00512', '98412 33091 · 1 Jan 1971', '9 visits · last 14 Oct'), ('Ram B. Thapa', 'P-01299', '98412 33091 · no date of birth', '1 booking, made online 19 Nov'),
                 'Same phone and a similar name: probably the same person', 'same'),
        dup_pair(('Pooja Shrestha', 'P-01244', '98411 20087 · 28 · F', '3 visits'), ('Ramesh Maharjan', 'P-00872', '98411 20087 · 52 · M', '11 visits'),
                 'Same phone, different names and ages: probably family', 'family'),
    ]
    return head(SUB, head_right(MG)) + box('', views('Duplicates') + ''.join(pairs), pad='16px 20px', gap=14)


def l_ro():
    inner = head(SUB + ' · read-only', '') + list_box(views() + table(ROWS) + pager())
    return pb(f'{T} · Read-only · Normal · P3 · changes', RO, inner)


# ---------------------------------------------------------------- forms

def sheet(title, sub, body, foot, width=560):
    return (f'<div style="position: absolute; inset: 0; background: rgba(0,0,0,0.16); z-index: 5"></div>'
            f'<div role="dialog" aria-modal="true" aria-labelledby="sh" style="position: absolute; top: 0; right: 0; bottom: 0; width: {width}px; box-sizing: border-box; background: var(--card); '
            f'box-shadow: -8px 0 32px rgba(0,0,0,0.14); display: flex; flex-direction: column; z-index: 6">'
            f'<div style="display: flex; align-items: flex-start; gap: 8px; padding: 20px 24px 12px; border-bottom: 1px solid var(--line)"><div style="flex: 1 1 auto"><h2 id="sh" style="margin: 0; font-size: 20px; font-weight: 600">{title}</h2>'
            f'<div style="color: var(--text2); margin-top: 2px">{sub}</div></div>{iconbtn("x", "Close")}</div>'
            f'<div style="flex: 1 1 auto; overflow: hidden; padding: 20px 24px; display: flex; flex-direction: column; gap: 16px">{body}</div>'
            f'<div style="display: flex; align-items: center; gap: 8px; padding: 14px 24px; border-top: 1px solid var(--line)">{foot}</div></div>')


def inp(v, ph=False, w='100%', focus=False, err=False):
    bd = '#b3261e' if err else ('#1b1b1b' if focus else 'rgba(0,0,0,0.16)')
    sh = '; box-shadow: 0 0 0 3px rgba(0,0,0,0.08)' if focus else ''
    return (f'<div style="width: {w}; box-sizing: border-box; height: 36px; display: flex; align-items: center; gap: 8px; padding: 0 12px; border-radius: 10px; border: {"2px" if focus or err else "1px"} solid {bd}; background: var(--card){sh}; '
            f'color: {"#6a6a6a" if ph else "var(--text)"}">{v}</div>')


def sel(v, w='100%'):
    return inp(f'<span style="flex: 1 1 auto">{v}</span>{svg("down", 16, 2)}', w=w)


def seg2(opts, on):
    return ('<div role="radiogroup" style="display: inline-flex; gap: 2px; padding: 2px; border-radius: 10px; background: var(--neutral)">'
            + ''.join(f'<button type="button" role="radio" aria-checked="{"true" if o == on else "false"}" style="height: 30px; padding: 0 12px; border-radius: 8px; border: 0; font-weight: 500; '
                      f'background: {"var(--card)" if o == on else "transparent"}; box-shadow: {"0 1px 2px rgba(0,0,0,0.12)" if o == on else "none"}; color: var(--text)">{o}</button>' for o in opts) + '</div>')


def lab(t, req=False, hint=''):
    r = ' <span style="color: var(--text2); font-weight: 400">(required)</span>' if req else ''
    h = f'<span style="color: var(--text2); font-size: 12px; font-weight: 400; margin-left: auto">{hint}</span>' if hint else ''
    return f'<span style="display: flex; align-items: baseline; gap: 6px; font-weight: 600">{t}{r}{h}</span>'


def f2(a, b):
    return f'<div style="display: grid; grid-template-columns: 1fr 1fr; gap: 12px">{a}{b}</div>'


def fld(label, control, hint='', req=False, right=''):
    h = f'<span style="color: var(--text2); font-size: 12px">{hint}</span>' if hint else ''
    return f'<div style="display: flex; flex-direction: column; gap: 6px">{lab(label, req, right)}{control}{h}</div>'


def group_title(t):
    return f'<h3 style="margin: 4px 0 0; font-size: 14px; font-weight: 600; color: var(--text2)">{t}</h3>'


def new_patient_body(dup=True):
    phone = inp('<span style="color: var(--text2)">+977</span><span>98510 23456</span>', focus=True)
    warn = (f'<div role="status" style="padding: 12px 14px; border-radius: 10px; background: #fae19e; color: #4b3900; display: flex; flex-direction: column; gap: 8px">'
            f'<span><strong>98510 23456 is Suman Khadka’s phone</strong> (P-01287, Khadka family). Is this person in his family, or is it Suman?</span>'
            f'<div style="display: flex; gap: 8px">{btn("Add to Khadka family", "primary", 32, "family")}{btn("It’s Suman: open his record", "neutral", 32)}</div></div>') if dup else ''
    return (f2(fld('Full name', inp('Aarav Khadka'), req=True), fld('Name in Nepali', inp('आरव खड्का'), 'Optional. Used in Nepali messages.'))
            + fld('Phone', phone, req=True) + warn
            + f2(fld('Gender', seg2(['Female', 'Male', 'Other'], 'Male')), fld('Date of birth', f'<div style="display: flex; gap: 8px">{inp("2073-05-12", w="160px")}{seg2(["BS", "AD"], "BS")}</div>', '28 Aug 2016 AD · age 9'))
            + f2(fld('Language', seg2(['Nepali', 'English'], 'Nepali')), fld('Preferred channel', sel('Family contact phone · WhatsApp')))
            + fld('Email', inp('Optional', ph=True))
            + group_title('Clinic')
            + f2(fld('Home branch', sel('Lalitpur')), fld('Old file number', inp('Optional', ph=True), 'From your paper files'))
            + fld('Medical alerts', f'<div>{btn("Add an alert", "neutral", 32, "plus")}</div>', 'Shows as “Not confirmed” until a practitioner confirms it.')
            + group_title('Messages')
            + f'<div style="display: flex; gap: 10px; align-items: flex-start">{checkbox(True)}<span>Service messages (confirmations, reminders) to the contact phone <span style="display: block; color: var(--text2); font-size: 12px">Giving a phone for a booking counts as agreeing. They can reply STOP at any time.</span></span></div>'
            + f'<div style="display: flex; gap: 10px; align-items: flex-start">{checkbox(False)}<span>Offers and news <span style="display: block; color: var(--text2); font-size: 12px">Tick only if the patient said yes. Recorded with your name and the time.</span></span></div>')


def f_new():
    foot = btn('Cancel', 'plain') + '<span style="flex: 1 1 auto"></span>' + btn('Save', 'neutral') + btn('Save and book', 'primary')
    return pb('Patient form · Front desk · New patient (same phone found) · P3 · changes', FD, fd_normal(),
              cover=sheet('New patient', 'Bright Smile · Lalitpur. P-number is given when you save.', new_patient_body(), foot, 600), h=1080, minh=1220)


def f_edit():
    body = (f2(fld('Full name', inp('Suman Khadka'), req=True), fld('Name in Nepali', inp('सुमन खड्का')))
            + fld('Phone', inp('<span style="color: var(--text2)">+977</span><span>98510 23456</span>'), 'Khadka family contact phone. Changing it changes it for Sita and Aarav too.', req=True)
            + f2(fld('Gender', seg2(['Female', 'Male', 'Other'], 'Male')), fld('Date of birth', f'<div style="display: flex; gap: 8px">{inp("14 Jan 1985", w="160px")}{seg2(["BS", "AD"], "AD")}</div>', '30 Poush 2041 BS · age 41'))
            + f2(fld('Language', seg2(['Nepali', 'English'], 'Nepali')), fld('Preferred channel', sel('WhatsApp, then SMS')))
            + fld('Email', inp('suman.khadka@gmail.com'))
            + fld('Address', inp('Jawalakhel, Lalitpur'))
            + f2(fld('Emergency contact', inp('Sita Khadka · wife')), fld('Emergency phone', inp('98412 60033')))
            + group_title('Clinic')
            + f2(fld('Home branch', sel('Lalitpur')), fld('Old file number', inp('2079/412')))
            + fld('How they found us', sel('Friend or family')))
    foot = btn('Cancel', 'plain') + '<span style="flex: 1 1 auto; color: var(--text2); font-size: 12px">Changes are logged with your name.</span>' + btn('Save changes', 'primary')
    from precord import record_inner
    return pb('Patient form · Front desk · Edit patient · alongside (CMD-65) · new', FD, record_inner(FD, 'Overview'),
              cover=sheet('Edit Suman Khadka', 'P-01287 · patient since March 2023', body, foot, 600), h=1080)


def f_alert():
    types = seg2(['Allergy', 'Condition', 'Medicine', 'Pregnancy', 'Other'], 'Condition')
    body = (fld('Type', types)
            + fld('What', inp('Diabetes, type 2', focus=True), 'Write it as the patient said it. The practitioner can reword it when confirming.')
            + fld('Details', '<div style="min-height: 60px; box-sizing: border-box; padding: 8px 12px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16)">Takes metformin 500 mg twice a day. Says sugar is “controlled”.</div>')
            + fld('Where this came from', seg2(['Patient told me', 'Form', 'Letter or report'], 'Patient told me'))
            + f'<div style="padding: 12px 14px; border-radius: 10px; background: var(--body); display: flex; gap: 8px; align-items: center">{chip("Not confirmed")}<span>Shows to everyone at once, marked “Not confirmed” until Dr. Ritu Joshi or another practitioner confirms it.</span></div>')
    from precord import record_inner
    return pb('Patient form · Front desk · Add a medical alert · P3 · new', FD, record_inner(FD, 'Overview'),
              cover=zdialog('Add a medical alert for Suman', body, btn('Cancel', 'plain') + btn('Add alert'), 600), h=1080)


def f_confirm():
    body = (f'<div style="display: flex; gap: 8px; align-items: center; flex-wrap: wrap">{chip("Not confirmed")}<span style="color: var(--text2)">Added by Suman on his intake form, 20 Nov, 7:42 pm</span></div>'
            + fld('Type', seg2(['Allergy', 'Condition', 'Medicine', 'Pregnancy', 'Other'], 'Condition'))
            + fld('Alert', inp('Type 2 diabetes, on metformin', focus=True), 'This is what everyone sees on the record and the calendar.')
            + fld('How serious', seg2(['Note', 'Caution', 'Danger'], 'Caution'), 'Caution shows amber; Danger shows red, like an allergy.')
            + fld('Practitioner’s note', '<div style="min-height: 52px; box-sizing: border-box; padding: 8px 12px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16)">HbA1c 6.8 in Oct per patient. Check sugar before surgery.</div>'))
    from precord import record_inner
    return pb('Patient form · Practitioner · Confirm a medical alert · P3 · new', PR, record_inner(PR, 'Overview'),
              cover=zdialog('Confirm the alert', body, btn('Remove alert', 'plain') + '<span style="flex: 1 1 auto"></span>' + btn('Cancel', 'neutral') + btn('Confirm'), 600), h=1080)


def f_send():
    def opt(on, title, desc, icon):
        return (f'<label style="flex: 1 1 0; display: flex; flex-direction: column; gap: 6px; padding: 12px 14px; border-radius: 12px; border: {"2px solid #1b1b1b" if on else "1px solid var(--line)"}">'
                f'<span style="display: flex; align-items: center; gap: 8px; font-weight: 600">{svg(icon, 18, 1.8)}{title}</span><span style="color: var(--text2); font-size: 12px">{desc}</span></label>')
    forms = (f'<div style="display: flex; flex-direction: column; gap: 8px">'
             f'<div style="display: flex; gap: 10px; align-items: center">{checkbox(True)}<span style="flex: 1 1 auto">Extraction consent</span>{chip("Needed today", "yellow")}</div>'
             f'<div style="display: flex; gap: 10px; align-items: center">{checkbox(False)}<span style="flex: 1 1 auto">Medical history</span><span style="color: var(--text2); font-size: 12px">Filled 20 Nov</span></div>'
             f'<div style="display: flex; gap: 10px; align-items: center">{checkbox(False)}<span style="flex: 1 1 auto">Photo consent (before and after)</span><span style="color: var(--text2); font-size: 12px">Not filled</span></div></div>')
    how = f'<div style="display: flex; gap: 8px">{opt(True, "On this device", "Hand the tablet to Suman. It locks to the form until he signs.", "tablet")}{opt(False, "Send a link", "WhatsApp, then SMS. Works for 3 days.", "send")}{opt(False, "Type it in", "From a paper form he signed.", "pen")}</div>'
    body = fld('Forms', forms) + fld('How', how) + small('Forms come from your specialty pack and are edited in Settings › Forms. A signed form is saved to the record as a PDF with the time and device.')
    from precord import record_inner
    return pb('Patient form · Front desk · Send or fill a form · P3 · new', FD, record_inner(FD, 'Forms and consents'),
              cover=zdialog('Forms for Suman', body, btn('Cancel', 'plain') + btn('Start on this device', 'primary', 36, 'tablet'), 640), h=1080)


def f_family():
    mem = ''.join(f'<div style="display: flex; align-items: center; gap: 10px; padding: 10px 0; border-top: 1px solid var(--line)">{avatar(i, 32)}<div style="flex: 1 1 auto"><div style="font-weight: 600">{n}</div>'
                  f'<div style="color: var(--text2); font-size: 12px">{m}</div></div>{r}</div>'
                  for i, n, m, r in (('SK', 'Suman Khadka', 'P-01287 · 41 · M · contact person', chip('Contact')), ('SK', 'Sita Khadka', 'P-01288 · 38 · F', '<span style="color: var(--text2)">Wife</span>'),
                                     ('AK', 'Aarav Khadka', 'P-01340 · 9 · M', '<span style="color: var(--text2)">Son</span>')))
    body = (fld('Family members', f'<div>{mem}</div>')
            + fld('Add someone', f'<div style="display: flex; gap: 8px">{inp("Search a patient, or add a new one", ph=True)}{btn("Add", "neutral")}</div>')
            + fld('Contact phone', sel('98510 23456 · Suman Khadka'), 'Reminders and notices for everyone in the family go here, and name the patient: “Aarav’s check-up is tomorrow at 4:00 pm.”')
            + small('Each person keeps their own record, notes and bills. A child’s own phone can be added later and used instead.'))
    from precord import record_inner
    return pb('Patient form · Front desk · Family · P3 · new', FD, record_inner(FD, 'Overview'), cover=zdialog('Khadka family', body, btn('Cancel', 'plain') + btn('Save'), 600), h=1080)


def f_archive():
    body = (p2('Suman’s record is hidden from the patient list and search. Agents stop messaging him. Nothing is deleted, and you can restore it at any time.')
            + fld('Why', seg2(['Created by mistake', 'Moved away', 'Asked to stop', 'Other'], 'Moved away'))
            + f'<div style="padding: 12px 14px; border-radius: 10px; background: #fae19e; color: #4b3900">He has a booking today at 12:15 pm and NPR 1,500 due. Archiving cancels the booking and keeps the due.</div>')
    from precord import record_inner
    return pb('Patient form · Manager · Archive · P3 · new', MG, record_inner(MG, 'Overview'), cover=zdialog('Archive Suman Khadka?', body, btn('Cancel', 'plain') + btn('Archive record'), 560), h=1080)


def f_erase():
    keep = ('<div style="display: grid; grid-template-columns: 1fr 1fr; gap: 12px">'
            '<div style="padding: 12px 14px; border-radius: 10px; background: var(--body); display: flex; flex-direction: column; gap: 4px"><span style="font-weight: 600">Erased</span>'
            '<span style="color: var(--text2)">Name, phone, email, address, photo, date of birth, family links, message threads, recordings</span></div>'
            '<div style="padding: 12px 14px; border-radius: 10px; background: var(--body); display: flex; flex-direction: column; gap: 4px"><span style="font-weight: 600">Kept, with no name</span>'
            '<span style="color: var(--text2)">Clinical notes, X-rays and payments, as the law requires. They show as “Erased patient P-01287”.</span></div></div>')
    body = (p2('Use this only when the patient asks in writing. It cannot be undone.') + keep
            + fld('Written request', f'<div style="display: flex; gap: 8px">{inp("Request-letter-2026-11-20.pdf")}{btn("Change", "neutral")}</div>', req=True)
            + fld('Type the patient’s name to confirm', inp('Suman Khadka', focus=True), req=True)
            + small('Logged in the audit log with your name, the time and the request.'))
    from precord import record_inner
    return pb('Patient form · Owner · Erase personal details · P3 · new', OW, record_inner(OW, 'Overview', archived=True),
              cover=zdialog('Erase Suman Khadka’s personal details', body, btn('Cancel', 'plain') + btn('Erase personal details'), 640), h=1080)


BOARDS = [
    ('PatListFrontDesk', '', l_fd), ('PatListFrontDeskPreview', '', l_fd_preview), ('PatListFrontDeskAttention', '', l_attention),
    ('PatListFrontDeskLoading', '', l_loading), ('PatListFrontDeskError', '', l_error), ('PatListFrontDeskNoResults', '', l_noresults),
    ('PatListOwnerEmpty', '', l_empty), ('PatListPractitioner', '', l_pr), ('PatListManagerBulk', '', l_mg_bulk),
    ('PatListManagerDupes', '', l_dupes), ('PatListManagerMerge', '', lambda: pb(f'{T} · Manager · Merge · P3 · changes', MG, l_dupes_inner(), cover=merge_dialog())),
    ('PatListReadOnly', '', l_ro),
    ('PatFormNew', '', f_new), ('PatFormEdit', '', f_edit), ('PatFormAlert', '', f_alert), ('PatFormConfirm', '', f_confirm),
    ('PatFormSend', '', f_send), ('PatFormFamily', '', f_family), ('PatFormArchive', '', f_archive), ('PatFormErase', '', f_erase),
]

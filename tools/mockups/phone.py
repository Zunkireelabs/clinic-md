# Phone boards (390 wide). Decided 2026-11-22: bottom bar with four tabs plus More; owner and practitioner first.
# Owner tabs: Home, Inbox, Calendar, Agents. Practitioner tabs: Home, Inbox, Calendar, Patients. Touch targets at least 44.
from kit import *
import os, json

W = 390
OWN, PRAC = 'owner', 'practitioner'
TABS = {OWN: ['Home', 'Inbox', 'Calendar', 'Agents'], PRAC: ['Home', 'Inbox', 'Calendar', 'Patients']}
WHO = {OWN: ('AS', 'Bright Smile', 'All branches', 9), PRAC: ('RJ', 'Bright Smile', 'Lalitpur branch', 2)}
ICON.update({'moon': 'M20 14.5A8 8 0 0 1 9.5 4a8 8 0 1 0 10.5 10.5z', 'chev': 'M9 6l6 6-6 6', 'back': 'M15 6l-6 6 6 6'})


def pchip(text, kind='gray'):
    return chip(text, kind)


def pbtn(text, kind='primary', full=False, icon=None):
    bg, ink = {'primary': ('var(--accent)', '#ffffff'), 'neutral': ('var(--neutral)', 'var(--text)'), 'plain': ('transparent', 'var(--text)')}[kind]
    ic = svg(icon, 18, 1.8) if icon else ''
    w = 'width: 100%; justify-content: center; ' if full else ''
    return (f'<button type="button" style="{w}flex: 0 0 auto; display: inline-flex; align-items: center; gap: 6px; height: 44px; padding: 0 16px; '
            f'border-radius: 10px; border: 0; font-weight: 500; white-space: nowrap; background: {bg}; color: {ink}">{ic}{text}</button>')


def topbar(role, title=None, back=None):
    ini, clinic, branch, _ = WHO[role]
    if back:
        left = (f'<button type="button" aria-label="Back to {back}" style="width: 44px; height: 44px; margin-left: -10px; border: 0; background: transparent; display: flex; align-items: center; justify-content: center">{svg("back", 22, 2)}</button>'
                f'<div style="flex: 1 1 auto; min-width: 0; font-weight: 600; font-size: 17px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis">{title}</div>')
    else:
        left = (f'<button type="button" aria-label="Switch branch: {clinic}, {branch}" style="flex: 1 1 auto; min-width: 0; height: 44px; display: flex; align-items: center; gap: 10px; border: 0; background: transparent; padding: 0; text-align: left; color: var(--text)">'
                f'<span style="flex: 0 0 32px; height: 32px; border-radius: 10px; background: var(--accent); color: #ffffff; display: flex; align-items: center; justify-content: center; font-weight: 700; font-size: 12px">BS</span>'
                f'<span style="min-width: 0"><span style="display: block; font-weight: 600">{clinic}</span><span style="display: block; color: var(--text2); font-size: 12px">{branch}</span></span>'
                f'{svg("down", 16, 2)}</button>')
    me = (f'<button type="button" aria-label="Your account" style="flex: 0 0 44px; height: 44px; border: 0; background: transparent; display: flex; align-items: center; justify-content: center">'
          f'<span style="width: 32px; height: 32px; border-radius: 9999px; background: #e2e2e2; display: flex; align-items: center; justify-content: center; font-weight: 600; font-size: 12px">{ini}</span></button>')
    return (f'<header style="flex: 0 0 auto; display: flex; align-items: center; gap: 8px; height: 56px; box-sizing: border-box; padding: 0 12px 0 16px; '
            f'background: var(--body); border-bottom: 1px solid var(--line)">{left}{me}</header>')


def bottombar(role, active):
    badge = WHO[role][3]
    items = []
    for t in TABS[role] + ['More']:
        on = t == active
        icon = 'more' if t == 'More' else t.lower()
        cur = ' aria-current="page"' if on else ''
        b = ''
        if t == 'Inbox' and badge:
            b = (f'<span style="position: absolute; top: 2px; left: calc(50% + 6px); min-width: 20px; height: 20px; box-sizing: border-box; padding: 0 6px; border-radius: 9999px; '
                 f'background: var(--accent); color: #ffffff; font-size: 12px; font-weight: 600; line-height: 20px; text-align: center">{badge}</span>')
        items.append(f'<a href="#"{cur} style="position: relative; flex: 1 1 0; min-width: 0; height: 56px; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 2px; '
                     f'text-decoration: none; font-size: 12px; font-weight: {600 if on else 500}; color: {"var(--text)" if on else "var(--text2)"}">'
                     f'<span style="width: 56px; height: 28px; border-radius: 9999px; display: flex; align-items: center; justify-content: center; background: {"var(--neutral)" if on else "transparent"}">{svg(icon, 22, 1.8)}</span>{t}{b}</a>')
    return (f'<nav aria-label="Main" style="flex: 0 0 auto; display: flex; padding: 4px 4px 20px; background: var(--card); border-top: 1px solid var(--line)">{"".join(items)}</nav>')


def pboard(title, role, body, active='Home', banner_html='', back=None, back_title=None, cover='', h=None):
    hh = h or 844
    if os.environ.get('MEASURE'):
        hh = 4000
    elif os.path.exists('heights.json'):
        hh = json.load(open('heights.json')).get(title, hh)
    top = topbar(role, back_title, back) if back else topbar(role)
    return f'''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>ClinicMD {title}</title>
<script src="./support.js"></script>
</head>
<body>
<x-dc>
<helmet>
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Figtree:wght@400;500;600;700&amp;family=Noto+Sans+Devanagari:wght@400;500;600&amp;display=swap">
<style>
body{{margin:0}}
a{{color:#000000}}a:hover{{color:#474747}}
button{{font:inherit;cursor:pointer}}
</style>
</helmet>
<div style="--body: #f1f1f1; --card: #ffffff; --line: rgba(0,0,0,0.08); --text: #000000; --text2: #474747; --accent: #1b1b1b; --neutral: rgba(0,0,0,0.06); --agent: #7B2FF7; --agent-muted: #F1EAFF; --on-agent-muted: #5A1FCF; position: relative; width: {W}px; height: {hh}px; overflow: hidden; display: flex; flex-direction: column; background: var(--body); color: var(--text); font-family: 'Figtree', 'Noto Sans Devanagari', -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, Helvetica, Arial, sans-serif; font-size: 16px; line-height: 1.45">{top}{banner_html}<main data-measure="1" style="flex: 1 1 auto; min-height: 0; overflow: hidden; padding: 16px 16px 24px; display: flex; flex-direction: column; gap: 24px">{body}</main>{bottombar(role, active)}{cover}</div>
</x-dc>
<script type="text/x-dc" data-dc-script data-props='{{"$preview":{{"width":{W},"height":{hh}}}}}'>
class Component extends DCLogic {{
renderVals() {{
return {{}};
}}
}}
</script>
</body>
</html>
'''


# ---------------------------------------------------------------- shared phone parts

def pbanner(strong, text, link):
    return (f'<div role="status" style="flex: 0 0 auto; padding: 12px 16px; background: #fae19e; color: #4b3900; font-size: 14px">'
            f'<span style="font-weight: 600">{strong}</span> {text} <a href="#" style="color: #4b3900; font-weight: 600; white-space: nowrap">{link}</a></div>')


def greet(title, sub, stat_label, stat_value, stat_change):
    return (f'<div style="display: flex; flex-direction: column; gap: 4px"><h1 style="margin: 0; font-size: 24px; font-weight: 600; line-height: 1.25">{title}</h1>'
            f'<p style="margin: 0; color: var(--text2); font-size: 14px">{sub}</p>'
            + (f'<div style="display: flex; align-items: center; gap: 8px; margin-top: 8px"><span style="font-size: 14px; color: var(--text2)">{stat_label}</span>'
               f'<span style="font-size: 17px; font-weight: 600; font-variant-numeric: tabular-nums">{stat_value}</span>{chip(stat_change, "green")}</div>' if stat_label else '')
            + '</div>')


def ask(ph):
    return (f'<form style="display: flex; align-items: center; gap: 8px; height: 52px; box-sizing: border-box; padding: 0 6px 0 14px; border-radius: 12px; background: var(--card); '
            f'box-shadow: 0 2px 4px rgba(0,0,0,0.05), 0 4px 8px rgba(0,0,0,0.10)">{svg("spark", 18, 1.8, "var(--agent)")}'
            f'<label style="flex: 1 1 auto; min-width: 0"><span style="position: absolute; width: 1px; height: 1px; overflow: hidden; clip: rect(0 0 0 0)">Ask or tell</span>'
            f'<input type="text" placeholder="{ph}" style="width: 100%; height: 40px; border: 0; outline: 0; background: transparent; font: inherit; font-size: 16px"></label>'
            f'<button type="button" aria-label="Send" style="flex: 0 0 40px; height: 40px; border-radius: 10px; border: 0; background: var(--accent); color: #ffffff; display: flex; align-items: center; justify-content: center">{svg("chev", 18, 2.2)}</button></form>')


def section(title, inner, right='', count=None):
    c = f'<span style="display: inline-flex; align-items: center; height: 22px; padding: 0 8px; border-radius: 9999px; background: var(--accent); color: #ffffff; font-size: 12px; font-weight: 600">{count}</span>' if count else ''
    r = f'<span style="margin-left: auto">{right}</span>' if right else ''
    return (f'<section style="display: flex; flex-direction: column; gap: 12px"><div style="display: flex; align-items: center; gap: 8px; min-height: 28px">'
            f'<h2 style="margin: 0; font-size: 20px; font-weight: 600; line-height: 1.3">{title}</h2>{c}{r}</div>{inner}</section>')


def pcard(chips, time, title, body='', why='', primary='', secondary=(), urgent=False):
    acts = ''
    if primary or secondary:
        sec = ''.join(pbtn(s, 'neutral' if i == 0 else 'plain') for i, s in enumerate(secondary))
        acts = (f'<div style="display: flex; flex-direction: column; gap: 8px">{pbtn(primary, "primary", True) if primary else ""}'
                + (f'<div style="display: flex; gap: 8px; flex-wrap: wrap">{sec}</div>' if sec else '') + '</div>')
    border = '1px solid var(--line)'  # urgency is the red chip, as on desktop; no coloured card borders
    return (f'<article style="border-radius: 12px; border: {border}; background: var(--card); padding: 16px; display: flex; flex-direction: column; gap: 10px">'
            f'<div style="display: flex; align-items: center; gap: 6px; flex-wrap: wrap">{chips}<span style="margin-left: auto; color: var(--text2); font-size: 12px; white-space: nowrap">{time}</span></div>'
            f'<h3 style="margin: 0; font-size: 17px; font-weight: 700; line-height: 1.35">{title}</h3>'
            + (f'<div style="font-size: 15px">{body}</div>' if body else '')
            + (f'<div style="color: var(--text2); font-size: 14px">{why}</div>' if why else '')
            + acts + '</article>')


def plist(rows):
    out = []
    for i, r in enumerate(rows):
        border = '' if i == 0 else 'border-top: 1px solid var(--line); '
        out.append(f'<div style="{border}display: flex; gap: 12px; padding: 12px 16px; align-items: flex-start">{r}</div>')
    return f'<div style="border-radius: 12px; border: 1px solid var(--line); background: var(--card)">{"".join(out)}</div>'


def appt(t, name, what, status, tone='green', extra=''):
    e = f' {chip(extra, "red" if "Allergy" in extra or "Diabetic" in extra else "gray")}' if extra else ''
    return (f'<span style="flex: 0 0 48px; font-variant-numeric: tabular-nums; color: var(--text2); font-size: 14px; padding-top: 2px">{t}</span>'
            f'<span style="flex: 1 1 auto; min-width: 0"><span style="display: block; font-weight: 600">{name}</span>'
            f'<span style="display: block; color: var(--text2); font-size: 14px">{what}</span>'
            f'<span style="display: flex; gap: 4px; flex-wrap: wrap; margin-top: 4px">{chip(status, tone)}{e}</span></span>')


def done_row(what, who, undo=False):
    u = '<a href="#" style="flex: 0 0 auto; font-weight: 500; font-size: 14px; padding: 12px 0; margin: -12px 0">Undo</a>' if undo else ''
    return (f'<span style="flex: 0 0 28px; height: 28px; border-radius: 9999px; background: var(--agent-muted); color: var(--on-agent-muted); display: flex; align-items: center; justify-content: center">{svg("spark", 14, 2)}</span>'
            f'<span style="flex: 1 1 auto; min-width: 0"><span style="display: block; font-weight: 500">{what}</span><span style="display: block; color: var(--text2); font-size: 14px">{who}</span></span>{u}')


def pcentre(icon, tone, title, text, actions=''):
    bg, ink = {'red': ('#ffc4be', '#76000c'), 'gray': ('#e2e2e2', '#1b1b1b'), 'green': ('#bce0bb', '#00490b'), 'agent': ('var(--agent-muted)', 'var(--on-agent-muted)')}[tone]
    a = f'<div style="display: flex; flex-direction: column; gap: 8px; width: 100%">{actions}</div>' if actions else ''
    return (f'<div style="border-radius: 12px; border: 1px solid var(--line); background: var(--card); display: flex; flex-direction: column; align-items: center; text-align: center; gap: 8px; padding: 24px 16px">'
            f'<div style="width: 40px; height: 40px; border-radius: 9999px; background: {bg}; color: {ink}; display: flex; align-items: center; justify-content: center">{svg(icon, 18, 2)}</div>'
            f'<div style="font-weight: 600; font-size: 17px">{title}</div><div style="color: var(--text2); font-size: 15px">{text}</div>{a}</div>')


def link(t):
    return f'<a href="#" style="font-weight: 500; font-size: 14px; display: inline-flex; align-items: center; min-height: 44px">{t}</a>'


def psk(h, w='100%', r=8):
    return f'<div style="width: {w}; height: {h}px; border-radius: {r}px; background: #d4d4d4"></div>'


def skel_card(h=120):
    return f'<div aria-busy="true" style="border-radius: 12px; border: 1px solid var(--line); background: var(--card); padding: 16px; display: flex; flex-direction: column; gap: 10px">{psk(14, "40%")}{psk(18, "85%")}{psk(h - 70)}</div>'


# ================================================================ HOME · OWNER

def briefing_card():
    items = [('Thursday is 40% empty at Lalitpur.', '12 patients there are due for their 6-month recall and have no booking.', 'Send recall messages'),
             ('Discounts at Baneshwor were NPR 24,000 this week,', 'about three times the usual. 9 of the 11 were given from one staff account.', 'Ask Kamala to review'),
             ('Dr. Joshi had 3 no-shows this week.', 'All were first-time patients who booked online without an advance.', 'Review the advance rule')]
    body = ''.join(f'<div style="display: flex; gap: 10px; padding: 10px 0; border-top: 1px solid var(--line)"><span style="flex: 0 0 24px; height: 24px; border-radius: 9999px; background: var(--neutral); display: flex; align-items: center; justify-content: center; font-size: 12px; font-weight: 600">{i}</span>'
                   f'<span style="flex: 1 1 auto"><span style="font-weight: 600">{a}</span> {b} <a href="#" style="display: inline-block; font-weight: 500; font-size: 14px; margin-top: 4px">{c}</a></span></div>' for i, (a, b, c) in enumerate(items, 1))
    return pcard(chip('Owner’s advisor', 'agent') + chip('Briefing'), '6:00 am', 'Three things worth your attention today',
                 f'<div style="margin-top: -4px">{body}</div>', 'Numbers come from the clinic’s records at 6:00 am.', '', ('Open full briefing',))


def budget_card(used=False):
    if used:
        return pcard(chip('Agents paused', 'yellow') + chip('Rule'), '2:10 am', 'AI budget for November is used up',
                     'NPR 8,000 of NPR 8,000. Agents stopped at 2:10 am. Reminders on fixed templates still send and 16 conversations are waiting for staff.',
                     'Raising it by NPR 2,500 covers the rest of November at this month’s rate.', 'Raise budget', ('View usage',))
    return pcard(chip('Budget', 'yellow') + chip('Rule'), '7:00 am', 'AI budget is 82% used with 9 days left in November',
                 'NPR 6,560 of NPR 8,000. At 100% agents pause, reminders on fixed templates still send, and patient care is never blocked.',
                 'Most of the rise is the Front desk agent at Lalitpur: 212 conversations this month.', 'Raise budget', ('View usage',))


def level_card():
    return pcard(chip('Suresh Bhandari asked') + chip('Front desk agent', 'agent'), 'Yesterday', 'Allow level 3 for booking conversations at Lalitpur?',
                 'At level 3 the agent books and reschedules by chat on its own, and hands off anything outside that. Today it drafts each booking for approval.',
                 '96% of its 140 booking drafts in the last 4 weeks were approved unchanged.', 'Allow level 3', ('View scorecard', 'Not now'))


def today_owner():
    rows = [f'<span style="flex: 1 1 auto"><span style="display: block; font-weight: 600">{b}</span><span style="display: block; color: var(--text2); font-size: 14px">{t}</span></span>'
            f'<span style="text-align: right"><span style="display: block; font-weight: 600; font-variant-numeric: tabular-nums">{p}</span><span style="display: block; color: var(--text2); font-size: 12px">by agents</span></span>'
            for b, t, p in (('Lalitpur', '31 bookings · 27 confirmed · NPR 14,500 collected so far', '68%'),
                            ('Baneshwor', '21 bookings · 18 confirmed · NPR 6,000 collected so far', '57%'))]
    return section('Today', plist(rows), link('Open calendar'))


def mine_owner():
    rows = [appt('9:00', 'Sunita Maharjan', 'Scaling · Chair 1', 'Arrived', 'gray'), appt('9:30', 'Rajan Shakya', 'Root canal, visit 2 · Chair 1', 'Confirmed'),
            appt('11:30', 'Nisha Pradhan', 'Braces adjustment · Chair 1', 'Confirmed'), appt('1:15', 'Kabita Bista', 'Crown preparation · Chair 1', 'Confirmed', extra='Allergy: latex')]
    return section('My patients', f'<div style="color: var(--text2); font-size: 14px; margin-top: -6px">Next 4 of 9 at Lalitpur</div>{plist(rows)}', link('My column'))


def done_owner(paused=False):
    rows = [done_row('48 of 52 patients confirmed for today', 'Follow-up agent · both branches'),
            done_row('Booked 6 appointments after hours', 'Front desk agent · Lalitpur 4, Baneshwor 2'),
            done_row('Collected NPR 9,000 from payment links', 'Collections agent · Lalitpur'),
            done_row('Restarted 2 unfinished treatment plans', 'Follow-up agent · Baneshwor · both booked')]
    right = '<span style="color: var(--text2); font-size: 12px">' + ('Paused at 2:10 am' if paused else 'Since 6:00 pm yesterday') + '</span>'
    return section('Done by agents', plist(rows) + link('See all agent activity'), right)


def owner_greet(n):
    return greet('Good morning, Dr. Sharma', f'Saturday 21 November · 2 branches · 52 bookings today · {n} things need you', 'Handled by agents', '64%', 'Up from 58%')


def home_owner(state='normal'):
    ban = ''
    if state == 'normal':
        needs = section('Needs you', briefing_card() + budget_card() + level_card(), count=3)
        g = owner_greet(3)
    elif state == 'paused':
        ban = pbanner('Agents are paused.', 'The AI budget for November is used up. Reminders on fixed templates still send.', 'Raise budget')
        needs = section('Needs you', budget_card(True) + level_card()
                        + pcentre('agents', 'gray', 'No briefing today', 'The Owner’s advisor was paused at 6:00 am. Today’s numbers are in Reports.', pbtn('Open reports', 'neutral', True)), count=2)
        g = owner_greet(2)
    elif state == 'error':
        err = pcard(chip('Owner’s advisor', 'agent') + chip('Briefing'), '6:00 am', 'This morning’s briefing is not ready',
                    'The advisor could not read the clinic’s numbers at 6:00 am. Nothing is wrong with your data. It will try again at 9:30.', '', 'Try now', ('Open reports',))
        needs = section('Needs you', err + budget_card() + level_card(), count=2)
        g = owner_greet(2)
    body = g + ask('Ask or tell') + needs + today_owner() + mine_owner() + done_owner(state == 'paused')
    st = {'normal': 'Normal', 'paused': 'Agents paused', 'error': 'Error (briefing)'}[state]
    return pboard(f'Home · Owner · {st} · Phone · P4 · changes', OWN, body, 'Home', ban)


def home_owner_empty():
    steps = [('Pick a specialty pack', 'Dental · labels, note template, forms and playbooks loaded', True), ('Branches and hours', 'Lalitpur · Sunday to Friday 9:00 to 6:00', True),
             ('Services and prices', '42 services from the dental pack, prices checked', True), ('Team', '5 people · 3 dentists linked to their logins', True),
             ('Connect channels', 'SMS sender and WhatsApp, so agents can message patients', False), ('Teach the clinic brain the basics', '6 questions: cancellation policy, payment options, directions and more', False),
             ('Import patients', 'Upload a spreadsheet; you check the result before anything is saved', False), ('Turn on confirmations and reminders', 'Starts at level 1: you approve each message at first', False)]
    rows = []
    for i, (t, d, ok) in enumerate(steps, 1):
        mark = (f'<span style="flex: 0 0 24px; height: 24px; border-radius: 9999px; background: #bce0bb; color: #00490b; display: flex; align-items: center; justify-content: center">{svg("check", 14, 2.4)}</span>' if ok else
                f'<span style="flex: 0 0 24px; height: 24px; border-radius: 9999px; background: var(--neutral); display: flex; align-items: center; justify-content: center; font-size: 12px; font-weight: 600">{i}</span>')
        go = '' if ok else svg('chev', 18, 2)
        rows.append(f'{mark}<span style="flex: 1 1 auto; min-width: 0"><span style="display: block; font-weight: 600; {"color: var(--text2)" if ok else ""}">{t}</span><span style="display: block; color: var(--text2); font-size: 14px">{d}</span></span>{go}')
    setup = section('Finish setting up', f'<div style="color: var(--text2); font-size: 14px; margin-top: -6px">4 of 8 done · the copilot can guide you: ask “help me connect WhatsApp”</div>{plist(rows)}')
    body = (greet('Welcome, Dr. Sharma', 'Bright Smile is set up with the dental pack · 4 of 8 setup steps done', '', '', '') + ask('Ask or tell') + setup
            + section('Today', pcentre('calendar', 'gray', 'No bookings yet', 'Bookings made by your team, online or by agents will appear here.', pbtn('New booking', 'neutral', True)), link('Open calendar'))
            + section('Done by agents', pcentre('spark', 'agent', 'Agents are not on yet', 'They start with the last setup step, once a channel is connected.')))
    return pboard('Home · Owner · Empty (new clinic) · Phone · P4 · changes', OWN, body, 'Home')


def home_loading(role):
    g = owner_greet(3) if role == OWN else prac_greet(4)
    body = (g + ask('Ask or tell') + section('Needs you', skel_card(170) + skel_card(150)) + section('Today', skel_card(110))
            + section('Done by agents', skel_card(130)))
    return pboard(f'Home · {"Owner" if role == OWN else "Practitioner"} · Loading · Phone · P{"4" if role == OWN else "3"} · changes', role, body, 'Home')


# ================================================================ HOME · PRACTITIONER

def prac_greet(n, sub=None):
    return greet('Good morning, Dr. Joshi', sub or f'Saturday 21 November · 7 patients today · 2 notes to sign', 'Notes signed same day', '92%', 'Up from 85%')


def gita_card():
    return pcard(chip('Urgent', 'red') + chip('Front desk agent handed off', 'agent'), '8:31 am', 'Gita Adhikari asks if swelling after her root canal is normal',
                 '“You started her root canal on Thursday. She says her cheek has been swollen since last night. I did not answer the clinical question. I told her a doctor will reply this morning.”',
                 'Clinical question · Messenger', 'Open conversation', ('Call Gita',), urgent=True)


def hari_card():
    note = ''.join(f'<div style="display: flex; flex-direction: column; gap: 2px; padding: 8px 0; border-top: 1px solid var(--line)"><span style="color: var(--text2); font-size: 12px">{k}</span><span style="font-size: 15px">{v}</span></div>'
                   for k, v in (('Complaint', 'Sensitivity to cold, upper left, for 3 weeks'), ('Findings', 'Caries on 26, distal surface; no pain on percussion'),
                                ('Treatment', 'Composite filling on 26, shade A2, under local anaesthesia (2% lignocaine)'), ('Next', 'Review in 6 months with scaling')))
    return pcard(chip('Scribe drafted', 'agent') + chip('Visit note · 6 min'), 'Yesterday', 'Note for Hari Prasad Koirala is ready to sign',
                 f'<div>{note}</div>', 'From the recording and the X-ray taken yesterday.', 'Review and sign', ('Open recording',))


def anju_card():
    return pcard(chip('Scribe drafted', 'agent'), 'Yesterday', 'Note for Anju Rai · Scaling', '', 'Drafted at 5:10 pm from a 4 min recording.', 'Review and sign')


def style_card():
    return pcard(chip('Scribe suggests', 'agent') + chip('Your note style'), 'This week', 'Write “patient” in full in your notes',
                 'You changed “pt” to “patient” in 10 of your last 12 notes. If you accept, I will write it in full from now on.', '', 'Accept', ('Reject',))


def prac_patients():
    rows = [appt('10:00', 'Asha Tamang', 'New patient consultation · Chair 2', 'Confirmed', extra='New patient'),
            appt('10:45', 'Kiran Basnet', 'Filling, lower right · Chair 2', 'Not confirmed', 'yellow'),
            appt('12:15', 'Suman Khadka', 'Extraction, upper right wisdom tooth · Chair 2', 'Confirmed', extra='Allergy: penicillin'),
            appt('1:30', 'Bimala Gurung', 'Crown fitting · Chair 2', 'Confirmed'), appt('2:30', 'Rohit Shrestha', 'Scaling · Chair 2', 'Confirmed'),
            appt('3:15', 'Sabina Magar', 'Root canal, visit 1 · Chair 2', 'Confirmed', extra='Diabetic'), appt('4:00', 'Dinesh Karki', 'Check-up · Chair 2', 'Confirmed')]
    return section('My patients today', f'<div style="color: var(--text2); font-size: 14px; margin-top: -6px">Scribe prepared summaries for all 7</div>{plist(rows)}', link('My column'))


def prac_done():
    rows = [done_row('Drafted 5 notes from yesterday’s visits', 'Scribe · 3 signed by you, 2 waiting'), done_row('Prepared pre-visit summaries for today', 'Scribe · 6:00 am · 7 patients'),
            done_row('Booked Gita Adhikari’s root canal visit 2 for 3 Dec', 'Front desk agent · Messenger · 7:15 pm', undo=True),
            done_row('Sent aftercare instructions to Ram Thapa', 'Follow-up agent · after his extraction · approved text')]
    return section('Done by agents', plist(rows) + link('See all agent activity'), '<span style="color: var(--text2); font-size: 12px">Since 6:00 pm yesterday</span>')


def home_prac(state='normal'):
    ban = ''
    if state == 'normal':
        needs = section('Needs you', gita_card() + hari_card() + anju_card() + style_card(), count=4)
        g = prac_greet(4)
    elif state == 'paused':
        ban = pbanner('Agents are paused.', 'The AI service is not responding. Scribe will not draft notes until it is back. Record as usual: recordings are kept and drafted then.', 'Details')
        needs = section('Needs you', gita_card() + hari_card() + anju_card(), count=3)
        g = prac_greet(3)
    elif state == 'error':
        needs = section('Needs you', pcentre('alert', 'red', 'Your notes and hand-offs did not load', 'Nothing was lost. Unsigned notes and patient questions are still waiting for you.', pbtn('Try again', 'neutral', True)))
        g = prac_greet(0, 'Saturday 21 November · 7 patients today')
    body = g + ask('Ask or tell') + needs + prac_patients() + prac_done()
    st = {'normal': 'Normal', 'paused': 'Agents paused (AI not responding)', 'error': 'Error'}[state]
    return pboard(f'Home · Practitioner · {st} · Phone · P3 · changes', PRAC, body, 'Home', ban)


def home_prac_empty():
    body = (greet('Good evening, Dr. Joshi', 'Saturday 21 November · all 7 patients seen · every note signed', 'Notes signed same day', '92%', 'Up from 85%') + ask('Ask or tell')
            + section('Needs you', pcentre('check', 'green', 'Nothing needs you', 'All 7 notes from today are signed. Patient questions for you will appear here.'))
            + section('My patients today', pcentre('moon', 'gray', 'No more patients today', 'Tomorrow you have 6 patients, the first at 10:00.', pbtn('Open tomorrow', 'neutral', True)), link('My column'))
            + section('Done by agents', pcentre('spark', 'agent', 'Nothing new since 5:00 pm', 'Everything agents did earlier today is in the activity log.') + link('See all agent activity')))
    return pboard('Home · Practitioner · Empty (day done) · Phone · P3 · changes', PRAC, body, 'Home')


BOARDS = [
    ('PhoneHomeOwnerNormal', '', lambda: home_owner()), ('PhoneHomeOwnerEmpty', '', home_owner_empty), ('PhoneHomeOwnerLoading', '', lambda: home_loading(OWN)),
    ('PhoneHomeOwnerError', '', lambda: home_owner('error')), ('PhoneHomeOwnerPaused', '', lambda: home_owner('paused')),
    ('PhoneHomePractitionerNormal', '', lambda: home_prac()), ('PhoneHomePractitionerEmpty', '', home_prac_empty), ('PhoneHomePractitionerLoading', '', lambda: home_loading(PRAC)),
    ('PhoneHomePractitionerError', '', lambda: home_prac('error')), ('PhoneHomePractitionerPaused', '', lambda: home_prac('paused')),
]

# Agents page boards: the Follow-up agent's page (Phase 2), every role and state.
from kit import *

FD, PR, MG, OW, RO = 'frontdesk', 'practitioner', 'manager', 'owner', 'readonly'
AH = 1240  # board height for the agent page
AGENT = chip('Follow-up agent', 'agent')


# ---------------------------------------------------------------- parts

def page(inner, top=''):
    return (f'<div style="flex: 1 1 auto; min-width: 0; overflow: hidden; display: flex; flex-direction: column">{top}'
            f'<div style="flex: 1 1 auto; min-height: 0; overflow: hidden; padding: 24px 32px 32px; display: flex; flex-direction: column; gap: 24px">{inner}</div></div>')


def header(sub, right=''):
    mark = (f'<span style="flex: 0 0 44px; height: 44px; border-radius: 12px; background: var(--agent-muted); color: var(--on-agent-muted); '
            f'display: flex; align-items: center; justify-content: center">{svg("spark", 22, 1.8)}</span>')
    return (f'<header style="display: flex; flex-direction: column; gap: 8px">'
            f'<nav aria-label="Breadcrumb" style="font-size: 12px; color: var(--text2)"><a href="#" style="color: var(--text2)">Agents</a> / Follow-up agent</nav>'
            f'<div style="display: flex; align-items: center; gap: 14px">{mark}<div style="flex: 1 1 auto; min-width: 0">'
            f'<h1 style="margin: 0; font-size: 24px; font-weight: 600; line-height: 1.25">Follow-up agent</h1>'
            f'<div style="color: var(--text2)">{sub}</div></div>'
            f'<div style="flex: 0 0 auto; display: flex; align-items: center; gap: 8px">{right}</div></div></header>')


def switch(on, label, disabled=False):
    bg = 'var(--accent)' if on else '#c6c6c6'
    if disabled:
        bg = '#e2e2e2' if not on else '#919191'
    x = 18 if on else 2
    dis = ' disabled' if disabled else ''
    return (f'<button type="button" role="switch" aria-checked="{"true" if on else "false"}" aria-label="{label}"{dis} '
            f'style="flex: 0 0 auto; position: relative; width: 38px; height: 22px; border-radius: 9999px; border: 0; padding: 0; background: {bg}">'
            f'<span style="position: absolute; top: 2px; left: {x}px; width: 18px; height: 18px; border-radius: 9999px; background: #ffffff"></span></button>')


def onoff(on=True, disabled=False, where='Lalitpur'):
    word = 'On' if on else 'Off'
    return (f'<span style="display: inline-flex; align-items: center; gap: 8px; font-weight: 500">{word} at {where}'
            f'{switch(on, "Follow-up agent on or off", disabled)}</span>')


def box(title, body, right='', pad='16px 20px', gap=12):
    h = (f'<div style="display: flex; align-items: center; gap: 8px"><h2 style="margin: 0; font-size: 17px; font-weight: 700; line-height: 1.35; flex: 1 1 auto">{title}</h2>{right}</div>'
         if title else '')
    return (f'<section style="padding: {pad}; border-radius: 12px; background: var(--card); border: 1px solid var(--line); display: flex; flex-direction: column; gap: {gap}px">{h}{body}</section>')


def badge(text, tone='green'):
    bg, ink = {'green': ('#bce0bb', '#00490b'), 'gray': ('#e2e2e2', '#1b1b1b'), 'red': ('#ffc4be', '#76000c')}[tone]
    return (f'<span style="display: inline-flex; align-items: center; height: 20px; padding: 0 8px; border-radius: 9999px; font-size: 12px; font-weight: 500; background: {bg}; color: {ink}; white-space: nowrap">{text}</span>')


def tile(label, value, change, tone, base):
    return (f'<div style="flex: 1 1 0; min-width: 0; padding: 16px 20px; border-radius: 12px; background: var(--card); border: 1px solid var(--line); display: flex; flex-direction: column; gap: 6px">'
            f'<div style="color: var(--text2); font-size: 12px; font-weight: 500">{label}</div>'
            f'<div style="display: flex; align-items: baseline; gap: 8px"><span style="font-size: 28px; font-weight: 600; font-variant-numeric: tabular-nums; line-height: 1.1">{value}</span>{badge(change, tone)}</div>'
            f'<div style="color: var(--text2); font-size: 12px">{base}</div></div>')


TILES_LALITPUR = [
    ('Confirmed before the visit', '82%', '+21 pts', 'green', 'Before the agent: 61% (4 weeks to 24 Oct)'),
    ('No-shows', '5.8%', '−5.4 pts', 'green', 'Before the agent: 11.2%'),
    ('Replies handled without staff', '91%', '+3 pts', 'green', '203 of 223 replies this week'),
    ('Not confirmed, sent to front desk', '9', 'this week', 'gray', 'Flagged at 6:00 pm the day before'),
]
TILES_ALL = [
    ('Confirmed before the visit', '78%', '+17 pts', 'green', 'Before the agent: 61% · both branches'),
    ('No-shows', '6.7%', '−4.3 pts', 'green', 'Before the agent: 11.0%'),
    ('Replies handled without staff', '89%', '+2 pts', 'green', '341 of 383 replies this week'),
    ('Not confirmed, sent to front desk', '17', 'this week', 'gray', 'Lalitpur 9 · Baneshwor 8'),
]


def tiles(t=TILES_LALITPUR):
    return f'<div style="display: flex; gap: 12px">{"".join(tile(*x) for x in t)}</div>'


def chart(values=(60, 62, 61, 70, 74, 77, 80, 82), label='Lalitpur'):
    # 8 weeks; agent on from week 3 (26 Oct). Bars neutral; the line is the baseline.
    W, Hc, left, bottom = 620, 150, 36, 22
    bw, gap = 46, 26
    weeks = ['4 Oct', '11 Oct', '18 Oct', '25 Oct', '1 Nov', '8 Nov', '15 Nov', 'This week']
    vals = values
    bars = []
    for i, v in enumerate(vals):
        x = left + 8 + i * (bw + gap)
        h = (v / 100) * (Hc - bottom - 8)
        y = Hc - bottom - h
        fill = '#1b1b1b' if i >= 3 else '#c6c6c6'
        bars.append(f'<rect x="{x}" y="{y:.1f}" width="{bw}" height="{h:.1f}" rx="4" fill="{fill}"></rect>'
                    f'<text x="{x + bw / 2}" y="{y - 5:.1f}" text-anchor="middle" font-size="11" fill="#474747">{v}%</text>'
                    f'<text x="{x + bw / 2}" y="{Hc - 6}" text-anchor="middle" font-size="11" fill="#474747">{weeks[i]}</text>')
    by = Hc - bottom - 0.61 * (Hc - bottom - 8)
    base = (f'<line x1="{left}" x2="{W}" y1="{by:.1f}" y2="{by:.1f}" stroke="#6a6a6a" stroke-dasharray="4 4"></line>'
            f'<text x="{left - 4}" y="{by + 4:.1f}" text-anchor="end" font-size="11" fill="#474747">61%</text>')
    svgc = (f'<svg role="img" aria-label="Confirmed before the visit, by week at {label}: {", ".join(str(v) + "%" for v in values[:3])} before the agent, then {", ".join(str(v) + "%" for v in values[3:])}" '
            f'width="100%" viewBox="0 0 {W} {Hc}" style="display: block">{base}{"".join(bars)}</svg>')
    legend = (f'<div style="display: flex; gap: 16px; font-size: 12px; color: var(--text2)">'
              f'<span style="display: inline-flex; align-items: center; gap: 6px"><span style="width: 10px; height: 10px; border-radius: 2px; background: #c6c6c6"></span>Before the agent</span>'
              f'<span style="display: inline-flex; align-items: center; gap: 6px"><span style="width: 10px; height: 10px; border-radius: 2px; background: #1b1b1b"></span>With the agent (on 25 Oct)</span>'
              f'<span style="display: inline-flex; align-items: center; gap: 6px"><span style="width: 14px; border-top: 1px dashed #6a6a6a"></span>Baseline 61%</span></div>')
    return box('Confirmed before the visit, by week', svgc + legend, small(label))


def level_chip(n):
    return {1: chip('Level 1 · Draft'), 2: chip('Level 2 · Auto'), 'rule': chip('Rule')}[n]


PLAYBOOKS = [
    # name, when, channels, level, last7, on
    ('Booking confirmation', 'When a booking is made', 'Patient’s channel, then SMS', 2, '96 sent', True),
    ('Day-before reminder', '1 day before, 9:00 am', 'WhatsApp → Viber → SMS', 1, '88 drafted · 86 approved', True),
    ('Reply to confirm', 'Patient replies YES or NO', 'Same channel', 2, '61 confirmed · 4 cancelled', True),
    ('Not confirmed by 6:00 pm', 'No reply by 6:00 pm the day before', 'To front desk on Home', 'rule', '9 flagged', True),
    ('Aftercare check-in', 'Day after an extraction or root canal', 'WhatsApp → SMS', 1, '12 drafted · 12 approved', True),
    ('Review request', 'Day after a completed visit', 'Email', 2, 'Off', False),
]


def playbooks(controls=True, status=None, rows=PLAYBOOKS, title='Playbooks', right=None, editable_note=''):
    head = ''.join(f'<th scope="col" style="text-align: left; padding: 8px 12px; font-size: 12px; font-weight: 600; color: var(--text2); white-space: nowrap">{h}</th>'
                   for h in ('Playbook', 'When', 'Channels', 'Level', 'Last 7 days', 'On'))
    body = []
    for i, (name, when, ch, lvl, last, on) in enumerate(rows):
        st = status[i] if status else ''
        sw = switch(on, f'{name} on or off', disabled=not controls)
        nm = f'<a href="#" style="font-weight: 600; text-decoration: none">{name}</a>' if controls else f'<span style="font-weight: 600">{name}</span>'
        body.append(f'<tr style="border-top: 1px solid var(--line)">'
                    f'<td style="padding: 12px">{nm}</td><td style="padding: 12px; color: var(--text2)">{when}</td>'
                    f'<td style="padding: 12px; color: var(--text2)">{ch}</td><td style="padding: 12px">{level_chip(lvl)}</td>'
                    f'<td style="padding: 12px; font-variant-numeric: tabular-nums">{st or last}</td><td style="padding: 12px">{sw}</td></tr>')
    table = (f'<table style="width: 100%; border-collapse: collapse; font-size: 14px"><thead><tr>{head}</tr></thead><tbody>{"".join(body)}</tbody></table>')
    if right is None:
        right = btn('New playbook', 'neutral', 32) if controls else ''
    note = f'<p style="margin: 0; color: var(--text2); font-size: 12px">{editable_note}</p>' if editable_note else ''
    return box(title, table + note, right, pad='16px 8px 8px', gap=8).replace('<div style="display: flex; align-items: center; gap: 8px"><h2', '<div style="display: flex; align-items: center; gap: 8px; padding: 0 12px"><h2', 1)


def act_row(time, what, who, how, outcome, undo=False, tone='gray', sel=False):
    u = btn('Undo', 'neutral', 28) if undo else ''
    bg = 'var(--neutral)' if sel else 'transparent'
    return (f'<div style="display: flex; align-items: center; gap: 12px; padding: 10px 12px; border-radius: 10px; background: {bg}">'
            f'<span style="flex: 0 0 64px; color: var(--text2); font-size: 12px; font-variant-numeric: tabular-nums">{time}</span>'
            f'<div style="flex: 1 1 auto; min-width: 0"><div style="font-weight: 500">{what}</div>'
            f'<div style="color: var(--text2); font-size: 12px">{who} · {how}</div></div>'
            f'{badge(outcome, tone)}<span style="flex: 0 0 64px; display: flex; justify-content: flex-end">{u}</span></div>')


R_RAM = ('9:15 am', 'Sent a day-before reminder to Ram Bahadur Thapa', 'SMS', 'Approved by Anita Karki', 'Delivered')
R_NISHA = ('8:20 am', 'Sent a booking confirmation to Nisha Pradhan', 'WhatsApp', 'Auto, level 2', 'Replied')
R_MAYA = ('8:14 am', 'Handed Maya Shrestha to front desk as urgent', 'WhatsApp', 'Aftercare reply: “still bleeding”', 'Anita took over')
R_RAJAN = ('8:05 am', 'Marked Rajan Shakya’s 9:30 am visit confirmed', 'Reply “Yes. Can I come at 5 instead?”', 'Rule: YES confirms', 'Confirmed')
R_ASHA = ('7:40 am', 'Sent a booking confirmation to Asha Tamang', 'Viber', 'Auto, level 2', 'Replied')
R_FLAG = ('Yesterday', 'Flagged 3 visits not confirmed by 6:00 pm', 'Home → Needs you', 'Rule', 'Sent to front desk')
R_GOPAL = ('9:05 am', 'Sent a booking confirmation to Gopal Shrestha', 'SMS', 'Fixed template, level 2', 'Delivered')
NORMAL_ROWS = [R_RAM, R_NISHA, R_MAYA, R_RAJAN, R_ASHA, R_FLAG]
PAUSED_AI_ROWS = [R_GOPAL, ('8:40 am', 'Agents paused: the AI service stopped responding', 'Level 1 drafts are held', 'System', 'Paused'), R_NISHA, R_MAYA, R_RAJAN, R_ASHA]
PAUSED_BUDGET_ROWS = [R_GOPAL, R_RAJAN, R_ASHA, ('6:12 am', 'Agents paused: the November AI budget is used up', 'Level 1 drafts are held', 'System', 'Paused'), R_FLAG]


def activity(undo=True, rows=None, title='Recent activity', sel=None):
    out = []
    for r in (rows or NORMAL_ROWS):
        t, what, who, how, outcome = r
        out.append(act_row(t, what, who, how, outcome, undo and r is R_RAJAN,
                           tone='red' if outcome == 'Paused' else 'gray', sel=(sel == 'rajan' and r is R_RAJAN)))
    return box(title, f'<div style="display: flex; flex-direction: column; gap: 2px; margin: 0 -8px">{"".join(out)}</div>',
               f'<a href="#" style="font-weight: 500; font-size: 14px">All activity</a>')


def suggestion(actions=True):
    head = (AGENT + small('Suggestion · Day-before reminder') + meta_time('Today, 7:00 am'))
    body = (p2('Your team approved <strong style="color: var(--text)">48 of the last 50</strong> reminder drafts without changes over 3 weeks. '
               'At level 2 the agent sends reminders from this template without asking. Replies still follow the rules, and anything unusual still goes to front desk.')
            + f'<p style="margin: 0; font-size: 12px; color: var(--text2)">Based on: 50 drafts from 1 to 21 Nov · 2 edited (both added a parking note) · <a href="#">See the drafts</a></p>')
    a = (btn('Move to level 2') + btn('See the 50 drafts', 'neutral') + btn('Not now', 'plain')) if actions else ''
    return card(head, 'Let the agent send day-before reminders on its own', body, a)


def side_card(title, rows, foot=''):
    r = ''.join(rows)
    return box(title, f'<div style="display: flex; flex-direction: column; gap: 10px">{r}</div>{foot}')


def kv2(k, v):
    return (f'<div style="display: flex; flex-direction: column; gap: 2px"><div style="color: var(--text2); font-size: 12px">{k}</div><div>{v}</div></div>')


def meter(pct, label):
    col = '#1b1b1b' if pct < 80 else '#8a5a00'
    return (f'<div style="display: flex; flex-direction: column; gap: 6px"><div role="progressbar" aria-valuenow="{pct}" aria-valuemin="0" aria-valuemax="100" aria-label="{label}" '
            f'style="height: 8px; border-radius: 9999px; background: #e2e2e2; overflow: hidden"><div style="width: {pct}%; height: 100%; background: {col}"></div></div></div>')


def autonomy_card(edit=None, ceiling_by='Dr. Anil Sharma'):
    rows = [kv2('Highest level allowed', f'Level 2 · Auto by rule {small("set by " + ceiling_by)}'),
            kv2('Level 3', 'Not available for this agent. Conversations are the Front desk agent’s job.'),
            kv2('Who may raise a playbook', 'Managers, up to the highest level. Every change is logged.')]
    foot = f'<div>{edit}</div>' if edit else ''
    return side_card('Autonomy', rows, foot)


def handoff_card():
    return side_card('Hand-offs go to', [
        kv2('Not confirmed, asks to change, unclear reply', 'Front desk at the branch (Anita Karki, Maya Rai)'),
        kv2('Anything clinical', 'The patient’s practitioner'),
        kv2('Urgent words (bleeding, swelling, pain)', 'Front desk as urgent, and the practitioner'),
    ])


def usage_card(pct=38, foot=None, warn=False):
    rows = [kv2('AI this month', f'NPR 1,520 of NPR 4,000 {small(str(pct) + "%")}' if not warn else f'NPR 4,000 of NPR 4,000 {small("100%")}'),
            meter(pct, 'AI budget used this month'),
            kv2('Messages sent', '1,240 this month · 420 by SMS, NPR 504'),
            kv2('Next reset', '1 Dec')]
    return side_card('Usage this month', rows, f'<div>{foot}</div>' if foot else '')


def teaching_card():
    return side_card('Teaching queue', [
        p2('<strong style="color: var(--text)">2 questions</strong> the agents could not answer are waiting for the front desk.'),
        f'<div style="display: flex; flex-direction: column; gap: 6px">'
        f'<div>“Is parking free at the Lalitpur branch?” {small("Asked by 3 patients")}</div>'
        f'<div>“Can I eat before a cleaning?” {small("Clinical: a practitioner approves")}</div></div>'
    ], f'<div>{btn("Open the teaching queue", "neutral", 32)}</div>')


def two_col(left, right):
    return (f'<div style="flex: 1 1 auto; min-height: 0; display: grid; grid-template-columns: minmax(0, 1fr) 320px; gap: 24px; align-items: start">'
            f'<div style="display: flex; flex-direction: column; gap: 24px; min-width: 0">{left}</div>'
            f'<div style="display: flex; flex-direction: column; gap: 24px">{right}</div></div>')


def error_box(title, text):
    return box('', centre('alert', 'red', title, text, btn('Try again', 'neutral')), pad='4px 20px')


def skel_box(h, title_w='40%'):
    return box('', f'{sk(title_w, 18)}<div style="height: {h}px; border-radius: 8px; background: #e6e6e6"></div>')


def skel_tiles():
    one = (f'<div style="flex: 1 1 0; padding: 16px 20px; border-radius: 12px; background: var(--card); border: 1px solid var(--line); display: flex; flex-direction: column; gap: 10px">'
           f'{sk("70%", 12)}{sk("50%", 28)}{sk("85%", 12)}</div>')
    return f'<div aria-busy="true" style="display: flex; gap: 12px">{one * 4}</div>'


def skel_rows(n):
    row = f'<div style="display: flex; gap: 12px; align-items: center; padding: 10px 0">{sk("64px", 12)}<div style="flex: 1 1 auto; display: flex; flex-direction: column; gap: 6px">{sk("60%", 14)}{sk("35%", 12)}</div>{sk("72px", 20, 9999)}</div>'
    return box('', sk('30%', 18) + f'<div aria-busy="true">{row * n}</div>')


def banner_ai():
    return banner('Agents are paused.', 'The AI service is not responding. Confirmations and reply-to-confirm still send from fixed templates. Reminder drafts wait until it is back.', 'Details')


def banner_budget(link='Ask Dr. Sharma to raise it'):
    return banner('Agents are paused.', 'The AI budget for November is used up. Confirmations and reply-to-confirm still send from fixed templates. Reminder and aftercare drafts wait.', link)


PAUSED_STATUS = ['Sending (fixed template)', 'Waiting: 14 drafts held', 'Sending (fixed template)', 'Running', 'Waiting: 3 drafts held', 'Off']


def dialog(title, body, actions, width=520):
    return (f'<div style="position: absolute; inset: 0; background: rgba(0,0,0,0.32); display: flex; align-items: center; justify-content: center">'
            f'<div role="dialog" aria-modal="true" aria-labelledby="dlg" style="width: {width}px; box-sizing: border-box; padding: 24px; border-radius: 16px; background: var(--card); display: flex; flex-direction: column; gap: 16px; box-shadow: 0 8px 32px rgba(0,0,0,0.18)">'
            f'<div style="display: flex; align-items: center"><h2 id="dlg" style="margin: 0; font-size: 20px; font-weight: 600; flex: 1 1 auto">{title}</h2>{iconbtn("x", "Close")}</div>'
            f'{body}<div style="display: flex; justify-content: flex-end; gap: 8px">{actions}</div></div></div>')


# ---------------------------------------------------------------- front desk (Anita)

FD_SUB = 'Confirms bookings, sends reminders and aftercare check-ins, and hands off anything it can’t do.'


def fd_right():
    return handoff_card() + teaching_card()


def fd_normal(sel=None, cover=''):
    left = (tiles() + chart() + activity(sel=sel)
            + playbooks(controls=False, right=small('Suresh Bhandari manages playbooks')))
    inner = header(FD_SUB, onoff(True, disabled=True)) + two_col(left, fd_right())
    return board('Agents · Front desk · Normal · P2 · new', FD, 6, page(inner), active='Agents', h=AH, cover=cover)


def fd_empty():
    body = centre('pause', 'gray', 'The Follow-up agent is off at Lalitpur',
                  'Suresh Bhandari (manager) turns it on. Until then, confirmations and reminders are sent by the front desk, as today.',
                  btn('Ask Suresh to turn it on', 'neutral'))
    left = box('', body, pad='24px 20px') + playbooks(controls=False, right=small('All off'),
                                                      rows=[(n, w, c, l, '—', False) for n, w, c, l, _, _ in PLAYBOOKS])
    inner = header(FD_SUB, onoff(False, disabled=True)) + two_col(left, fd_right())
    return board('Agents · Front desk · Empty (agent off) · P2 · new', FD, 6, page(inner), active='Agents', h=AH)


def fd_loading():
    left = skel_tiles() + skel_box(150) + skel_rows(6) + skel_rows(4)
    right = skel_box(120, '50%') + skel_box(100, '50%')
    inner = header(FD_SUB, sk('120px', 22, 9999)) + two_col(left, right)
    return board('Agents · Front desk · Loading · P2 · new', FD, 6, page(inner), active='Agents', h=AH)


def fd_error():
    left = (error_box('The scorecard did not load', 'Activity and playbooks below still work. Nothing has changed for patients.')
            + activity() + playbooks(controls=False, right=small('Suresh Bhandari manages playbooks')))
    inner = header(FD_SUB, onoff(True, disabled=True)) + two_col(left, fd_right())
    return board('Agents · Front desk · Error (scorecard) · P2 · new', FD, 6, page(inner), active='Agents', h=AH)


def fd_paused():
    left = (tiles() + activity(rows=PAUSED_AI_ROWS)
            + playbooks(controls=False, status=PAUSED_STATUS, right=small('Suresh Bhandari manages playbooks')))
    inner = header(FD_SUB, chip('Paused', 'yellow') + onoff(True, disabled=True)) + two_col(left, fd_right())
    return board('Agents · Front desk · Agents paused · P2 · new', FD, 11, page(inner, banner_ai()), active='Agents', h=AH)


def fd_undo():
    reasons = ''.join(f'<button type="button" aria-pressed="{"true" if i == 0 else "false"}" style="height: 32px; padding: 0 12px; border-radius: 9999px; '
                      f'border: 1px solid {"#1b1b1b" if i == 0 else "rgba(0,0,0,0.16)"}; background: {"#1b1b1b" if i == 0 else "transparent"}; color: {"#ffffff" if i == 0 else "var(--text)"}; font-size: 12px; font-weight: 500">{r}</button>'
                      for i, r in enumerate(['Misread the reply', 'Wrong patient', 'Wrong time', 'Other']))
    drawer = (f'<div style="position: absolute; inset: 0; background: rgba(0,0,0,0.24)">'
              f'<aside role="dialog" aria-modal="true" aria-labelledby="dr" style="position: absolute; top: 0; right: 0; bottom: 0; width: 480px; box-sizing: border-box; padding: 24px; background: var(--card); display: flex; flex-direction: column; gap: 20px; box-shadow: -8px 0 32px rgba(0,0,0,0.14)">'
              f'<div style="display: flex; align-items: center; gap: 8px">{AGENT}{small("Rule · Reply to confirm · 8:05 am")}<span style="margin-left: auto">{iconbtn("x", "Close")}</span></div>'
              f'<h2 id="dr" style="margin: 0; font-size: 20px; font-weight: 600; line-height: 1.3">Marked Rajan Shakya’s 9:30 am visit confirmed</h2>'
              f'<section style="display: flex; flex-direction: column; gap: 8px"><h3 style="margin: 0; font-size: 14px; font-weight: 600">What the patient wrote</h3>'
              f'<div style="padding: 10px 14px; border-radius: 12px; border: 1px solid var(--line); background: var(--body)">Yes. Can I come at 5 instead?</div>'
              f'{small("SMS · 8:03 am, reply to the day-before reminder")}</section>'
              f'<section style="display: flex; flex-direction: column; gap: 8px"><h3 style="margin: 0; font-size: 14px; font-weight: 600">What the agent did, and why</h3>'
              f'{kv("Rule", "“YES confirms”: the reply started with “Yes”")}{kv("Booking", "Today 9:30 am · Scaling · Dr. Sharma · Chair 2 → Confirmed")}{kv("Sent", "“You are confirmed for 9:30 today with Dr. Sharma.” at 8:05 am")}</section>'
              f'<section style="display: flex; flex-direction: column; gap: 8px; padding: 16px; border-radius: 12px; background: var(--body)"><h3 style="margin: 0; font-size: 14px; font-weight: 600">Undo</h3>'
              f'{p2("The booking goes back to <strong style='color: var(--text)'>Not confirmed</strong> and the conversation comes to you in Inbox, so you can offer 5:00 pm. Rajan is not messaged automatically.")}</section>'
              f'<section style="display: flex; flex-direction: column; gap: 8px"><h3 style="margin: 0; font-size: 14px; font-weight: 600">What went wrong? <span style="font-weight: 400; color: var(--text2)">(optional)</span></h3>'
              f'<div style="display: flex; flex-wrap: wrap; gap: 8px">{reasons}</div>'
              f'{small("Marked actions join the agent’s test set, so the next version is checked against them.")}</section>'
              f'<div style="margin-top: auto; display: flex; justify-content: flex-end; gap: 8px">{btn("Cancel", "plain")}{btn("Undo and take over")}</div></aside></div>')
    return fd_normal(sel='rajan', cover=drawer).replace('Agents · Front desk · Normal · P2 · new', 'Agents · Front desk · Undo an action · P2 · new')


# ---------------------------------------------------------------- manager (Suresh)

MG_SUB = FD_SUB


def mg_right(usage_foot=None):
    return autonomy_card() + usage_card(foot=usage_foot) + handoff_card()


def mg_normal(cover=''):
    left = tiles() + suggestion() + chart() + playbooks() + activity()
    inner = header(MG_SUB, btn('Activity log', 'neutral', 32) + onoff(True)) + two_col(left, mg_right())
    return board('Agents · Manager · Normal · P2 · new', MG, 6, page(inner), active='Agents', h=1560, cover=cover)


def mg_empty():
    steps = [
        ('1', 'Check the three starting playbooks', 'Confirmation, day-before reminder and reply to confirm are ready, with Bright Smile’s templates in English and Nepali.', True),
        ('2', 'Preview a reminder on a real patient', 'See exactly what Ram Bahadur Thapa would get for his visit on Wednesday.', False),
        ('3', 'Turn the agent on at level 1', 'Every reminder is a draft that front desk approves on Home, until you raise it.', False),
    ]
    rows = ''.join(
        f'<div style="display: flex; gap: 12px; padding: 12px 0; border-top: {"0" if i == 0 else "1px solid var(--line)"}">'
        f'<span style="flex: 0 0 28px; height: 28px; border-radius: 9999px; background: {"#bce0bb" if done else "#e2e2e2"}; color: {"#00490b" if done else "#1b1b1b"}; display: flex; align-items: center; justify-content: center; font-weight: 600; font-size: 12px">{svg("check", 14, 2.2) if done else n}</span>'
        f'<div style="flex: 1 1 auto"><div style="font-weight: 600">{t}</div><div style="color: var(--text2)">{d}</div></div></div>'
        for i, (n, t, d, done) in enumerate(steps))
    setup = box('Set up the Follow-up agent at Lalitpur', f'<div>{rows}</div><div style="display: flex; gap: 8px">{btn("Preview a reminder")}{btn("Turn on at level 1", "neutral")}</div>',
                small('1 of 3 done'))
    off = [(n, w, c, l, '—', False) for n, w, c, l, _, _ in PLAYBOOKS]
    left = setup + box('', centre('reports', 'gray', 'No results yet',
                                  'The scorecard starts the week the agent is turned on, compared with the 4 weeks before: confirmed 61%, no-shows 11.2%.'), pad='4px 20px') + playbooks(rows=off)
    inner = header(MG_SUB, onoff(False)) + two_col(left, autonomy_card() + handoff_card())
    return board('Agents · Manager · Empty (not set up) · P2 · new', MG, 6, page(inner), active='Agents', h=AH)


def mg_loading():
    left = skel_tiles() + skel_box(110) + skel_box(150) + skel_rows(6)
    right = skel_box(120, '50%') + skel_box(140, '50%') + skel_box(100, '50%')
    inner = header(MG_SUB, sk('120px', 22, 9999)) + two_col(left, right)
    return board('Agents · Manager · Loading · P2 · new', MG, 6, page(inner), active='Agents', h=AH)


def mg_error():
    left = (tiles() + suggestion() + playbooks()
            + error_box('Activity did not load', 'The agent is still working. The scorecard and playbooks above are up to date.'))
    inner = header(MG_SUB, btn('Activity log', 'neutral', 32) + onoff(True)) + two_col(left, mg_right())
    return board('Agents · Manager · Error (activity) · P2 · new', MG, 6, page(inner), active='Agents', h=1400)


def mg_paused():
    st = ['Sending (fixed template)', 'Waiting: 14 drafts held', 'Sending (fixed template)', 'Running', 'Waiting: 3 drafts held', 'Off']
    left = tiles() + playbooks(status=st) + activity(rows=PAUSED_BUDGET_ROWS)
    right = autonomy_card() + usage_card(100, btn('Ask Dr. Sharma to raise it', 'neutral', 32), warn=True) + handoff_card()
    inner = header(MG_SUB, chip('Paused', 'yellow') + btn('Activity log', 'neutral', 32) + onoff(True)) + two_col(left, right)
    return board('Agents · Manager · Agents paused (budget) · P2 · new', MG, 16, page(inner, banner_budget()), active='Agents', h=1400)


def mg_raise():
    body = (p2('From now on the agent sends day-before reminders from the approved template, in each patient’s language, without asking anyone first.')
            + f'<div style="display: flex; flex-direction: column; gap: 10px; padding: 16px; border-radius: 12px; background: var(--body)">'
            + kv('Stays the same', 'Replies follow the rules: YES confirms; anything else goes to front desk.')
            + kv('Who is told', 'Front desk sees each reminder in Done by agents on Home.')
            + kv('Going back', 'Move it back to level 1 at any time. The change is logged with your name.') + '</div>'
            + small('Allowed: Dr. Anil Sharma set the highest level for this agent to 2.'))
    return mg_normal(cover=dialog('Move “Day-before reminder” to level 2?', body, btn('Cancel', 'plain') + btn('Move to level 2'))).replace(
        'Agents · Manager · Normal · P2 · new', 'Agents · Manager · Raise a level · P2 · new')


def field(label, inner, hint=''):
    h = f'<span style="color: var(--text2); font-size: 12px">{hint}</span>' if hint else ''
    return (f'<div style="display: flex; flex-direction: column; gap: 6px"><span style="font-weight: 600">{label}</span>{inner}{h}</div>')


def inputbox(text, w='100%'):
    return (f'<div style="width: {w}; box-sizing: border-box; height: 36px; display: flex; align-items: center; padding: 0 12px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16); background: var(--card)">{text}</div>')


def radio(on, title, desc, disabled=False):
    ring = '#1b1b1b' if on else ('#c6c6c6' if disabled else '#6a6a6a')
    dot = '<span style="position: absolute; inset: 4px; border-radius: 9999px; background: #1b1b1b"></span>' if on else ''
    col = 'var(--text2)' if disabled else 'var(--text)'
    return (f'<label style="display: flex; gap: 12px; padding: 12px 14px; border-radius: 12px; border: {"2px solid #1b1b1b" if on else "1px solid var(--line)"}; color: {col}">'
            f'<span style="flex: 0 0 18px; height: 18px; margin-top: 1px; position: relative; border-radius: 9999px; border: 2px solid {ring}; box-sizing: border-box">{dot}</span>'
            f'<span><span style="display: block; font-weight: 600">{title}</span><span style="display: block; color: var(--text2); font-size: 12px">{desc}</span></span></label>')


def mg_editor():
    chan = ''.join(
        f'<div style="display: flex; align-items: center; gap: 10px; height: 40px; padding: 0 12px; border-radius: 10px; border: 1px solid var(--line); background: var(--card)">'
        f'<span style="color: var(--text2); font-variant-numeric: tabular-nums">{i + 1}</span><span style="flex: 1 1 auto; font-weight: 500">{c}</span>{small(n)}'
        f'<span aria-hidden="true" style="color: #919191">⋮⋮</span></div>'
        for i, (c, n) in enumerate([('WhatsApp', '62% of patients agreed'), ('Viber', '48%'), ('SMS', 'everyone with a mobile')]))
    tabs_ = (f'<div role="tablist" style="display: flex; gap: 4px">'
             f'<button type="button" role="tab" aria-selected="true" style="height: 28px; padding: 0 10px; border-radius: 10px; border: 0; background: var(--neutral); font-size: 12px; font-weight: 500">English</button>'
             f'<button type="button" role="tab" aria-selected="false" style="height: 28px; padding: 0 10px; border-radius: 10px; border: 0; background: transparent; color: var(--text2); font-size: 12px; font-weight: 500">नेपाली</button></div>')
    fld = lambda t: f'<span style="padding: 0 4px; border-radius: 4px; background: #e2e2e2; font-size: 12px">{t}</span>'
    msg = (f'<div style="padding: 12px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16); line-height: 1.7">Namaste {fld("first name")} ji, this is Bright Smile. Your {fld("treatment")} is tomorrow, {fld("date")}, at {fld("time")} with {fld("practitioner")} at our {fld("branch")} branch. '
           f'Reply YES to confirm, or tell us if you need another time.</div>')
    left = (
        field('Name', inputbox('Day-before reminder'))
        + field('When', f'<div style="display: flex; align-items: center; gap: 8px">{inputbox("1 day before the visit", "220px")}<span>at</span>{inputbox("9:00 am", "120px")}</div>',
                'Not sent if the booking was made less than 24 hours before the visit.')
        + field('Channels, in order', f'<div style="display: flex; flex-direction: column; gap: 6px">{chan}</div>',
                'The agent uses the first channel the patient agreed to. Patients who agreed to none get no message.')
        + field('Quiet hours', f'<div style="display: flex; align-items: center; gap: 8px">{inputbox("8:00 pm", "120px")}<span>to</span>{inputbox("7:00 am", "120px")}</div>',
                'Nothing is sent in quiet hours; it waits until 7:00 am.')
        + field(f'<span style="display: flex; align-items: center; gap: 12px">Message {tabs_}</span>', msg,
                'Grey fields fill from the booking. The patient gets the language in their record.')
        + field('When the patient replies', f'<div style="display: flex; flex-direction: column; gap: 6px">'
                f'{kv("YES", "Mark confirmed (Reply to confirm playbook)")}{kv("Asks to change", "Hand off to front desk")}{kv("No reply by 6 pm", "Flag on Home (Not confirmed playbook)")}</div>')
        + field('Autonomy', f'<div style="display: flex; flex-direction: column; gap: 8px">'
                f'{radio(True, "Level 1 · Draft", "The agent drafts each reminder; front desk approves it on Home.")}'
                f'{radio(False, "Level 2 · Auto by rule", "The agent sends from this template without asking.")}'
                f'{radio(False, "Level 3 · Conversational", "Not available: Dr. Anil Sharma allows up to level 2 for this agent.", disabled=True)}</div>')
    )
    phone = (f'<div style="border-radius: 16px; border: 1px solid var(--line); background: var(--body); padding: 16px; display: flex; flex-direction: column; gap: 10px">'
             f'<div style="display: flex; align-items: center; gap: 8px">{avatar("RT", 28)}<div><div style="font-weight: 600">Ram Bahadur Thapa</div>{small("SMS · +977 985-3301456 · English")}</div></div>'
             f'<div style="align-self: flex-end; max-width: 92%; padding: 10px 14px; border-radius: 12px 12px 4px 12px; background: var(--agent-muted)">Namaste Ram ji, this is Bright Smile. Your check-up is tomorrow, Wed 25 Nov, at 11:00 am with Dr. Joshi at our Lalitpur branch. Reply YES to confirm, or tell us if you need another time.</div>'
             f'{small("Would send Tue 24 Nov at 9:00 am, by SMS (WhatsApp and Viber not agreed) · 1 SMS, NPR 1.20")}</div>')
    right = box('Preview on a real patient', f'{inputbox("Ram Bahadur Thapa · Wed 25 Nov 11:00 · Dr. Joshi")}{phone}'
                f'<div>{btn("Send a test to my phone", "neutral", 32)}</div>')
    hist = side_card('Changes', [kv2('21 Nov · Suresh Bhandari', 'Added the branch name to the message'),
                                 kv2('25 Oct · Suresh Bhandari', 'Turned on at level 1')])
    head = (f'<header style="display: flex; flex-direction: column; gap: 8px"><nav aria-label="Breadcrumb" style="font-size: 12px; color: var(--text2)">'
            f'<a href="#" style="color: var(--text2)">Agents</a> / <a href="#" style="color: var(--text2)">Follow-up agent</a> / Day-before reminder</nav>'
            f'<div style="display: flex; align-items: center; gap: 12px"><h1 style="margin: 0; font-size: 24px; font-weight: 600; flex: 1 1 auto">Day-before reminder</h1>'
            f'{AGENT}{level_chip(1)}<span style="display: inline-flex; align-items: center; gap: 8px; font-weight: 500">On{switch(True, "Playbook on or off")}</span></div></header>')
    form = (f'<div style="display: grid; grid-template-columns: minmax(0, 1fr) 380px; gap: 24px; align-items: start">'
            f'{box("", left, pad="20px 24px", gap=22)}<div style="display: flex; flex-direction: column; gap: 24px">{right}{hist}</div></div>')
    foot = (f'<div style="display: flex; align-items: center; gap: 8px; padding-top: 4px">{small("Changes apply to reminders not yet sent. Every change is logged.")}'
            f'<span style="margin-left: auto"></span>{btn("Cancel", "plain")}{btn("Save changes")}</div>')
    return board('Agents · Manager · Playbook editor · P2 · new', MG, 6, page(head + form + foot), active='Agents', h=1300)


# ---------------------------------------------------------------- owner (Dr. Anil Sharma)

def branch_table(paused=False):
    head = ''.join(f'<th scope="col" style="text-align: left; padding: 8px 12px; font-size: 12px; font-weight: 600; color: var(--text2)">{h}</th>'
                   for h in ('Branch', 'Confirmed', 'No-shows', 'Reminders at', 'Agent'))
    rows = [('Lalitpur', '82%', '5.8%', level_chip(1), 'Paused' if paused else 'On', 'Suggestion: level 2'),
            ('Baneshwor', '74%', '7.9%', level_chip(1), 'Paused' if paused else 'On', 'Started 8 Nov')]
    body = ''.join(f'<tr style="border-top: 1px solid var(--line)"><td style="padding: 12px; font-weight: 600">{b}</td>'
                   f'<td style="padding: 12px; font-variant-numeric: tabular-nums">{c}</td><td style="padding: 12px; font-variant-numeric: tabular-nums">{n}</td>'
                   f'<td style="padding: 12px">{l} {small(note)}</td><td style="padding: 12px">{chip(s, "yellow" if paused else "green")}</td></tr>'
                   for b, c, n, l, s, note in rows)
    return box('By branch, this week', f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{head}</tr></thead><tbody>{body}</tbody></table>', pad='16px 8px 8px', gap=8).replace(
        '<div style="display: flex; align-items: center; gap: 8px"><h2', '<div style="display: flex; align-items: center; gap: 8px; padding: 0 12px"><h2', 1)


OW_SUB = 'Confirms bookings, sends reminders and aftercare check-ins at both branches.'


def ow_right(usage=None):
    return (autonomy_card(btn('Change limits', 'neutral', 32), ceiling_by='you')
            + (usage or usage_card(foot=btn('Change budget', 'neutral', 32))) + handoff_card())


def ow_normal(cover='', readonly=False):
    pb = playbooks(controls=not readonly, right=(small('Shown for Lalitpur · managers edit') if not readonly else ''))
    left = tiles(TILES_ALL) + branch_table() + chart((60, 61, 62, 66, 70, 73, 76, 78), 'Both branches') + pb
    if readonly:
        right = (autonomy_card(ceiling_by='Dr. Anil Sharma') + usage_card() + handoff_card())
        right_hdr = chip('View only') + onoff(True, disabled=True, where='both branches')
    else:
        right = ow_right()
        right_hdr = btn('Activity log', 'neutral', 32) + onoff(True, where='both branches')
    inner = header(OW_SUB, right_hdr) + two_col(left, right)
    role = RO if readonly else OW
    t = 'Agents · Read-only · Normal (view only) · P2 · new' if readonly else 'Agents · Owner · Normal · P2 · new'
    return board(t, role, 0 if readonly else 9, page(inner), active='Agents', h=1480, cover=cover)


def ow_empty():
    body = (p2('AI is off for Bright Smile, so no agent can work yet. Turning it on is a decision for the owner.')
            + f'<div style="display: flex; flex-direction: column; gap: 10px; padding: 16px; border-radius: 12px; background: var(--body)">'
            + kv('What is sent', 'The booking, the patient’s first name and language, and the message thread. No medical history for this agent.')
            + kv('Providers', 'Listed in Settings → AI and privacy, with what each one receives.')
            + kv('Budget', 'You set a monthly limit. At 80% you are warned. Patient care is never blocked.') + '</div>'
            + f'<div style="display: flex; gap: 8px">{btn("Review and turn on AI")}{btn("Read what agents can do", "neutral")}</div>')
    left = box('Turn on AI for Bright Smile', body) + box('', centre('reports', 'gray', 'No results yet',
                                                                    'The scorecard starts the week the agent is turned on, compared with the 4 weeks before.'), pad='4px 20px')
    lim = side_card('Autonomy', [kv2('Highest level allowed', 'Not set. You choose it when you turn AI on.')])
    use = side_card('Usage this month', [kv2('AI', 'Off'), kv2('Messages sent by agents', 'None')])
    inner = header(OW_SUB, onoff(False, disabled=True, where='both branches')) + two_col(left, lim + use)
    return board('Agents · Owner · Empty (AI off) · P2 · new', OW, 9, page(inner), active='Agents', h=AH)


def ow_loading():
    left = skel_tiles() + skel_box(90) + skel_box(150) + skel_rows(5)
    right = skel_box(120, '50%') + skel_box(140, '50%') + skel_box(100, '50%')
    inner = header(OW_SUB, sk('120px', 22, 9999)) + two_col(left, right)
    return board('Agents · Owner · Loading · P2 · new', OW, 9, page(inner), active='Agents', h=AH)


def ow_error():
    use = box('', centre('alert', 'red', 'Usage did not load', 'The budget still applies. Agents keep working.', btn('Try again', 'neutral')), pad='4px 12px')
    left = (tiles(TILES_ALL) + branch_table() + chart((60, 61, 62, 66, 70, 73, 76, 78), 'Both branches')
            + playbooks(right=small('Shown for Lalitpur · managers edit')))
    right = autonomy_card(btn('Change limits', 'neutral', 32), ceiling_by='you') + use + handoff_card()
    inner = header(OW_SUB, btn('Activity log', 'neutral', 32) + onoff(True, where='both branches')) + two_col(left, right)
    return board('Agents · Owner · Error (usage) · P2 · new', OW, 9, page(inner), active='Agents', h=AH)


def ow_paused():
    top = banner('Agents are paused.', 'The AI budget for November is used up. Confirmations and reply-to-confirm still send from fixed templates. 17 reminder drafts are waiting.', '')
    top = top.replace('<a href="#" style="flex: 0 0 auto; white-space: nowrap; color: #4b3900; font-weight: 600"></a>', btn('Raise budget', 'primary', 32))
    left = tiles(TILES_ALL) + branch_table(paused=True) + playbooks(status=PAUSED_STATUS, right=small('Shown for Lalitpur'))
    right = (autonomy_card(btn('Change limits', 'neutral', 32), ceiling_by='you')
             + usage_card(100, btn('Raise budget', 'neutral', 32), warn=True) + handoff_card())
    inner = header(OW_SUB, chip('Paused', 'yellow') + btn('Activity log', 'neutral', 32) + onoff(True, where='both branches')) + two_col(left, right)
    return board('Agents · Owner · Agents paused (budget) · P2 · new', OW, 16, page(inner, top), active='Agents', h=1400)


def ow_limits():
    def lv(n, on, dis=False, label=''):
        return (f'<button type="button" aria-pressed="{"true" if on else "false"}"{" disabled" if dis else ""} style="height: 32px; padding: 0 12px; border-radius: 10px; '
                f'border: {"0" if on else "1px solid rgba(0,0,0,0.16)"}; background: {"#1b1b1b" if on else "transparent"}; color: {"#ffffff" if on else ("#919191" if dis else "var(--text)")}; font-size: 12px; font-weight: 500">{label or n}</button>')
    rows = [
        ('Follow-up agent', 'Confirmations, reminders, aftercare', lv(1, False) + lv(2, True) + lv(3, False, True, '3 · not for this agent')),
        ('Front desk agent', 'Comes in Phase 5', small('Not set up')),
        ('Scribe', 'Consultation notes', small('Always level 1: the practitioner signs')),
        ('Collections agent', 'Comes in Phase 5', small('Not set up')),
    ]
    tbl = ''.join(f'<div style="display: flex; align-items: center; gap: 12px; padding: 12px 0; border-top: {"0" if i == 0 else "1px solid var(--line)"}">'
                  f'<div style="flex: 1 1 auto"><div style="font-weight: 600">{a}</div>{small(d)}</div><div style="display: flex; gap: 6px">{c}</div></div>'
                  for i, (a, d, c) in enumerate(rows))
    body = (p2('The highest level each agent may reach at Bright Smile. Managers can raise a playbook up to this level, never above it.')
            + f'<div>{tbl}</div>'
            + field('Monthly AI budget', f'<div style="display: flex; align-items: center; gap: 8px">{inputbox("NPR 4,000", "160px")}{small("Warn me at 80%. Patient care is never blocked.")}</div>'))
    return ow_normal(cover=dialog('Limits for agents', body, btn('Cancel', 'plain') + btn('Save limits'), width=620)).replace(
        'Agents · Owner · Normal · P2 · new', 'Agents · Owner · Limits and budget · P2 · new')


# ---------------------------------------------------------------- practitioner, read-only

def pr_none():
    body = centre('lock', 'gray', 'Agents is for the front desk, managers and the owner',
                  'You see what agents did for your patients on Home and in Inbox: hand-offs, aftercare replies and notes to sign.',
                  btn('Go to Home', 'neutral'))
    inner = (f'<div style="flex: 1 1 auto; display: flex; align-items: center; justify-content: center">'
             f'<div style="border-radius: 12px; border: 1px solid var(--line); background: var(--card)">{body}</div></div>')
    return board('Agents · Practitioner · No access · P2 · new', PR, 1, page(inner), active='', h=900)


def ro_normal():
    return ow_normal(readonly=True)


BOARDS = [
    ('AgentsFrontDeskNormal', '', fd_normal), ('AgentsFrontDeskEmpty', '', fd_empty), ('AgentsFrontDeskLoading', '', fd_loading),
    ('AgentsFrontDeskError', '', fd_error), ('AgentsFrontDeskPaused', '', fd_paused), ('AgentsFrontDeskUndo', '', fd_undo),
    ('AgentsManagerNormal', '', mg_normal), ('AgentsManagerEmpty', '', mg_empty), ('AgentsManagerLoading', '', mg_loading),
    ('AgentsManagerError', '', mg_error), ('AgentsManagerPaused', '', mg_paused), ('AgentsManagerRaise', '', mg_raise),
    ('AgentsManagerEditor', '', mg_editor),
    ('AgentsOwnerNormal', '', ow_normal), ('AgentsOwnerEmpty', '', ow_empty), ('AgentsOwnerLoading', '', ow_loading),
    ('AgentsOwnerError', '', ow_error), ('AgentsOwnerPaused', '', ow_paused), ('AgentsOwnerLimits', '', ow_limits),
    ('AgentsPractitionerNoAccess', '', pr_none), ('AgentsReadOnlyNormal', '', ro_normal),
]

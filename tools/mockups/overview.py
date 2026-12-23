# Agents overview (/agents): the list of agents. Phase 2: only live agents get a card (principle 4: hidden, not mocked).
from kit import *
from agents import (FD, PR, MG, OW, RO, page, box, badge, tile, switch, two_col, error_box, skel_box, skel_tiles,
                    banner_ai, banner_budget, side_card, kv2, meter, centre, level_chip, suggestion)

def tabs_bar(role, sel='Agents'):
    items = ['Agents', 'Activity', 'Clinic brain'] + (['Usage and budget'] if role in (MG, OW, RO) else [])
    out = []
    for t in items:
        on = t == sel
        out.append(f'<a href="#"{" aria-current=\"page\"" if on else ""} style="height: 36px; display: inline-flex; align-items: center; padding: 0 2px; '
                   f'text-decoration: none; font-weight: {600 if on else 500}; color: {"var(--text)" if on else "var(--text2)"}; border-bottom: 2px solid {"#1b1b1b" if on else "transparent"}">{t}'
                   f'{"<span style=&quot;margin-left: 6px&quot;></span>" if False else ""}</a>')
    return (f'<nav aria-label="Agents sections" style="display: flex; gap: 24px; border-bottom: 1px solid var(--line)">{"".join(out)}</nav>')


def head(role, sub, right=''):
    return (f'<header style="display: flex; flex-direction: column; gap: 16px"><div style="display: flex; align-items: center; gap: 12px">'
            f'<div style="flex: 1 1 auto; min-width: 0"><h1 style="margin: 0; font-size: 24px; font-weight: 600; line-height: 1.25">Agents</h1>'
            f'<div style="color: var(--text2)">{sub}</div></div><div style="display: flex; align-items: center; gap: 8px">{right}</div></div>'
            f'{tabs_bar(role)}</header>')


def share_tiles(where='Lalitpur', allb=False):
    t = [
        ('Handled by agents', '46%' if not allb else '43%', '+9 pts', 'green',
         'Of confirmations, reminders and replies this week' + (' · both branches' if allb else '')),
        ('Actions this week', '612' if not allb else '1,038', '', 'gray', 'Sent, confirmed, flagged or drafted'),
        ('Waiting for approval', '14' if not allb else '23', 'on Home', 'gray', 'Reminder and aftercare drafts'),
        ('Undone by staff', '2' if not allb else '3', 'of 612' if not allb else 'of 1,038', 'gray', 'Both joined the test set'),
    ]
    out = []
    for label, v, ch, tone, base in t:
        b = badge(ch, tone) if ch else ''
        out.append(tile(label, v, ch, tone, base).replace(badge(ch, tone), b) if not ch else tile(label, v, ch, tone, base))
    return f'<div style="display: flex; gap: 12px">{"".join(out)}</div>'


def agent_card(name, what, status, status_tone, level, metrics, foot='', action=None, muted=False):
    mark = (f'<span style="flex: 0 0 40px; height: 40px; border-radius: 12px; background: var(--agent-muted); color: var(--on-agent-muted); '
            f'display: flex; align-items: center; justify-content: center">{svg("spark", 20, 1.8)}</span>')
    m = ''.join(f'<div style="flex: 1 1 0; min-width: 0; display: flex; flex-direction: column; gap: 2px"><div style="color: var(--text2); font-size: 12px">{k}</div>'
                f'<div style="display: flex; align-items: baseline; gap: 6px"><span style="font-size: 20px; font-weight: 600; font-variant-numeric: tabular-nums">{v}</span>{small(n)}</div></div>'
                for k, v, n in metrics)
    mrow = f'<div style="display: flex; gap: 16px; padding: 14px 0; border-top: 1px solid var(--line); border-bottom: 1px solid var(--line)">{m}</div>' if metrics else ''
    a = action if action is not None else btn('Open', 'neutral', 32)
    f = f'<div style="color: var(--text2); font-size: 12px; flex: 1 1 auto">{foot}</div>'
    return (f'<article style="padding: 20px; border-radius: 12px; background: var(--card); border: 1px solid var(--line); display: flex; flex-direction: column; gap: 14px">'
            f'<div style="display: flex; align-items: center; gap: 12px">{mark}<div style="flex: 1 1 auto; min-width: 0">'
            f'<h2 style="margin: 0; font-size: 17px; font-weight: 700; line-height: 1.35"><a href="#" style="text-decoration: none">{name}</a></h2>'
            f'<div style="color: var(--text2)">{what}</div></div><div style="display: flex; gap: 6px; align-items: center">{chip(status, status_tone)}{level}</div></div>'
            f'{mrow}<div style="display: flex; align-items: center; gap: 12px">{f}{a}</div></article>')


FU_WHAT = 'Confirmations, reminders, reply to confirm, aftercare check-ins'
SC_WHAT = 'Recording to note in the consultation; the practitioner signs'


def fu_card(role, state='normal', where='Lalitpur'):
    lvl = chip('Levels 1–2')
    if state == 'off':
        return agent_card('Follow-up agent', FU_WHAT, f'Off at {where}', 'gray', '', [],
                          'Confirmations and reminders are sent by hand until it is on.',
                          btn('Set up', 'primary', 32) if role == MG else btn('Open', 'neutral', 32))
    st, tone = (f'On at {where}', 'green') if state == 'normal' else ('Paused', 'yellow')
    metrics = [('Confirmed before the visit', '82%' if where == 'Lalitpur' else '78%', 'was 61%'),
               ('No-shows', '5.8%' if where == 'Lalitpur' else '6.7%', 'was 11.2%' if where == 'Lalitpur' else 'was 11.0%'),
               ('Drafts waiting', '14' if where == 'Lalitpur' else '23', 'on Home')]
    foot = ('1 suggestion: let it send day-before reminders on its own' if role in (MG, OW) and state == 'normal' else
            'Paused: confirmations still send from fixed templates; drafts wait' if state != 'normal' else
            '5 playbooks on · Suresh Bhandari manages them')
    return agent_card('Follow-up agent', FU_WHAT, st, tone, lvl, metrics, foot)


def sc_card(role, state='normal', where='Lalitpur'):
    if state == 'off':
        return agent_card('Scribe', SC_WHAT, 'Off', 'gray', '', [], 'Turned on per practitioner, once AI is on for the clinic.', btn('Open', 'neutral', 32))
    st, tone = ('On for 2 practitioners', 'green') if state in ('normal', 'budget') else ('Paused', 'yellow')
    metrics = [('Notes signed the same day', '18 of 21', 'this week'),
               ('Draft kept unedited', '64%', 'of note text'),
               ('Consultations recorded', '21', 'this week')]
    foot = ('Dr. Anil Sharma and Dr. Ritu Joshi · always level 1: the practitioner signs' if state == 'normal' else
            'Keeps working when the budget is used up: a budget never blocks patient care' if state == 'budget' else
            'Paused: practitioners write notes by hand until the AI service is back')
    return agent_card('Scribe', SC_WHAT, st, tone, chip('Level 1 · Draft'), metrics, foot)


def right_col(role, paused=False, budget_err=False):
    out = []
    if role in (MG, OW, RO):
        if budget_err:
            out.append(box('', centre('alert', 'red', 'Usage did not load', 'The budget still applies. Agents keep working.', btn('Try again', 'neutral')), pad='4px 12px'))
        else:
            pct = 100 if paused else 38
            used = 'NPR 4,000 of NPR 4,000' if paused else 'NPR 1,520 of NPR 4,000'
            f = ''
            if role == OW:
                f = btn('Raise budget' if paused else 'Change budget', 'primary' if paused else 'neutral', 32)
            elif role == MG and paused:
                f = btn('Ask Dr. Sharma to raise it', 'neutral', 32)
            out.append(side_card('AI budget this month', [kv2('Used', f'{used} {small(str(pct) + "%")}'), meter(pct, 'AI budget used'),
                                                          kv2('Resets', '1 Dec')], f'<div>{f}</div>' if f else ''))
    if role in (FD, MG, OW):
        out.append(side_card('Clinic brain', [
            p2('<strong style="color: var(--text)">2 questions</strong> are waiting in the teaching queue.'),
            kv2('Facts the agents use', '86 entries · last changed 20 Nov by Suresh')],
            f'<div>{btn("Open the teaching queue", "neutral", 32)}</div>'))
    if role in (MG, OW):
        out.append(side_card('Limits', [kv2('Highest levels', 'Follow-up 2 · Scribe 1 (always)'),
                                        kv2('Set by', 'Dr. Anil Sharma' if role == MG else 'You')],
                             f'<div>{btn("Change limits", "neutral", 32)}</div>' if role == OW else ''))
    return ''.join(out)


SUB = {FD: 'What the agents do at Lalitpur, and what they need from you.',
       MG: 'The agents working at Lalitpur, how well they do, and what they need from you.',
       OW: 'The agents working at Bright Smile, both branches.',
       RO: 'The agents working at Bright Smile, both branches.'}
BADGE = {FD: 6, MG: 6, OW: 9, RO: 0}
TITLE = {FD: 'Front desk', MG: 'Manager', OW: 'Owner', RO: 'Read-only'}


def b(role, state, inner, top='', h=1000):
    return board(f'Agents overview · {TITLE[role]} · {state} · P2 · new', role, BADGE[role] if 'paused' not in state.lower() else 16 if role in (MG, OW) else 11,
                 page(inner, top), active='Agents', h=h)


def normal(role):
    where = 'both branches' if role in (OW, RO) else 'Lalitpur'
    cards = fu_card(role, where=where) + sc_card(role, where=where)
    sug = suggestion() if role == MG else ''
    right_hdr = chip('View only') if role == RO else ''
    left = share_tiles(allb=role in (OW, RO)) + sug + cards
    inner = head(role, SUB[role], right_hdr) + two_col(left, right_col(role))
    return b(role, 'Normal' + (' (view only)' if role == RO else ''), inner)


def empty(role):
    if role == OW:
        body = (p2('AI is off for Bright Smile, so no agent can work yet. Turning it on is a decision for the owner.')
                + f'<div style="display: flex; gap: 8px">{btn("Review and turn on AI")}{btn("Read what agents can do", "neutral")}</div>')
        left = box('Turn on AI for Bright Smile', body) + fu_card(role, 'off', 'both branches') + sc_card(role, 'off')
        inner = head(role, SUB[role]) + two_col(left, side_card('AI budget this month', [kv2('AI', 'Off')]))
        return b(role, 'Empty (AI off)', inner)
    if role == MG:
        intro = box('', centre('agents', 'gray', 'No agents are working at Lalitpur yet',
                               'Start with the Follow-up agent: it confirms bookings and sends reminders. Front desk approves every draft until you raise its level.',
                               btn('Set up the Follow-up agent')), pad='8px 20px')
    else:
        intro = box('', centre('agents', 'gray', 'No agents are working at Lalitpur yet',
                               'Suresh Bhandari (manager) turns them on. Until then, confirmations and reminders are sent by the front desk, as today.',
                               btn('Ask Suresh', 'neutral')), pad='8px 20px')
    left = intro + fu_card(role, 'off') + sc_card(role, 'off')
    inner = head(role, SUB[role]) + two_col(left, right_col(role).split('<section')[0] + ''.join('<section' + x for x in right_col(role).split('<section')[1:]))
    return b(role, 'Empty (no agents on)', inner)


def loading(role):
    card = skel_box(150, '35%')
    left = skel_tiles() + card + card
    right = skel_box(110, '50%') + skel_box(90, '50%')
    inner = head(role, SUB[role]) + two_col(left, right)
    return b(role, 'Loading', inner)


def error(role):
    where = 'both branches' if role in (OW, RO) else 'Lalitpur'
    if role == FD:
        left = error_box('The numbers did not load', 'The agents are still working. Their cards below are up to date.') + fu_card(role, where=where) + sc_card(role, where=where)
        r = right_col(role)
    elif role == MG:
        left = share_tiles() + suggestion() + error_box('The agent list did not load', 'The agents are still working. Approvals on Home are not affected.')
        r = right_col(role)
    else:
        left = share_tiles(allb=True) + fu_card(role, where=where) + sc_card(role, where=where)
        r = right_col(role, budget_err=True)
    inner = head(role, SUB[role]) + two_col(left, r)
    t = {FD: 'Error (numbers)', MG: 'Error (agent list)', OW: 'Error (budget)'}[role]
    return b(role, t, inner)


def paused(role):
    where = 'both branches' if role == OW else 'Lalitpur'
    if role == FD:
        top = banner_ai()
    elif role == MG:
        top = banner_budget()
    else:
        top = banner('Agents are paused.', 'The AI budget for November is used up. Confirmations and reply-to-confirm still send from fixed templates. Drafts wait until it is raised.', '')
        top = top.replace('<a href="#" style="flex: 0 0 auto; white-space: nowrap; color: #4b3900; font-weight: 600"></a>', btn('Raise budget', 'primary', 32))
    left = share_tiles(allb=role == OW) + fu_card(role, 'paused', where) + sc_card(role, 'paused' if role == FD else 'budget')
    inner = head(role, SUB[role], chip('Paused', 'yellow')) + two_col(left, right_col(role, paused=True))
    return b(role, 'Agents paused' + (' (AI down)' if role == FD else ' (budget)'), inner, top)


BOARDS = []
for role, key in ((FD, 'FrontDesk'), (MG, 'Manager'), (OW, 'Owner')):
    for st, fn in (('Normal', normal), ('Empty', empty), ('Loading', loading), ('Error', error), ('Paused', paused)):
        BOARDS.append((f'AgentsList{key}{st}', '', (lambda r=role, f=fn: f(r))))
BOARDS.append(('AgentsListReadOnlyNormal', '', lambda: normal(RO)))

# Agents tabs: Activity, Clinic brain, Usage and budget (Phase 2).
from kit import *
from agents import (FD, PR, MG, OW, RO, page, box, badge, tile, two_col, error_box, skel_box, skel_tiles, skel_rows,
                    banner_ai, banner_budget, side_card, kv2, meter, centre, dialog, field, inputbox)

BADGE = {FD: 6, MG: 6, OW: 9, RO: 0}
TITLE = {FD: 'Front desk', MG: 'Manager', OW: 'Owner', RO: 'Read-only'}


def tabs_bar(role, sel):
    items = ['Agents', 'Activity', 'Clinic brain'] + (['Usage and budget'] if role in (MG, OW, RO) else [])
    out = []
    for t in items:
        on = t == sel
        cur = ' aria-current="page"' if on else ''
        out.append(f'<a href="#"{cur} style="height: 36px; display: inline-flex; align-items: center; padding: 0 2px; text-decoration: none; '
                   f'font-weight: {600 if on else 500}; color: {"var(--text)" if on else "var(--text2)"}; border-bottom: 2px solid {"#1b1b1b" if on else "transparent"}">{t}</a>')
    return f'<nav aria-label="Agents sections" style="display: flex; gap: 24px; border-bottom: 1px solid var(--line)">{"".join(out)}</nav>'


def head(role, sel, sub, right=''):
    return (f'<header style="display: flex; flex-direction: column; gap: 16px"><div style="display: flex; align-items: center; gap: 12px">'
            f'<div style="flex: 1 1 auto; min-width: 0"><h1 style="margin: 0; font-size: 24px; font-weight: 600; line-height: 1.25">Agents</h1>'
            f'<div style="color: var(--text2)">{sub}</div></div><div style="display: flex; align-items: center; gap: 8px">{right}</div></div>'
            f'{tabs_bar(role, sel)}</header>')


def b(screen, role, state, inner, top='', badge_n=None):
    n = BADGE[role] if badge_n is None else badge_n
    return board(f'{screen} · {TITLE[role]} · {state} · P2 · new', role, n, page(inner, top), active='Agents', h=1000)


def ag(name):
    return chip(name, 'agent')


def dd(label):
    return (f'<button type="button" style="flex: 0 0 auto; display: inline-flex; align-items: center; gap: 6px; height: 32px; padding: 0 10px; border-radius: 10px; '
            f'border: 1px solid rgba(0,0,0,0.16); background: var(--card); font-size: 12px; font-weight: 500">{label}{svg("down", 14, 2)}</button>')


def pill(label, on=False):
    return (f'<button type="button" aria-pressed="{"true" if on else "false"}" style="flex: 0 0 auto; height: 32px; padding: 0 12px; border-radius: 9999px; '
            f'border: {"0" if on else "1px solid rgba(0,0,0,0.16)"}; background: {"#1b1b1b" if on else "transparent"}; color: {"#ffffff" if on else "var(--text)"}; font-size: 12px; font-weight: 500">{label}</button>')


def search(ph):
    return (f'<label style="flex: 0 0 260px; display: flex; align-items: center; gap: 8px; height: 32px; box-sizing: border-box; padding: 0 10px; border-radius: 10px; border: 1px solid var(--line); background: var(--card); color: var(--text2)">'
            f'{svg("search", 14, 1.8)}<span style="position: absolute; width: 1px; height: 1px; overflow: hidden; clip: rect(0 0 0 0)">{ph}</span>'
            f'<input type="text" placeholder="{ph}" style="flex: 1 1 auto; min-width: 0; border: 0; outline: 0; background: transparent; font: inherit; font-size: 12px"></label>')


# ================================================================ ACTIVITY

ROWS_TODAY = [
    # time, agent, what, how, outcome, tone, action, branch
    ('9:20 am', 'Scribe', 'Drafted the note for Sabina Magar’s consultation', 'Dr. Ritu Joshi signed it at 9:41 am', 'Signed', 'green', '', 'Lalitpur'),
    ('9:15 am', 'Follow-up', 'Sent a day-before reminder to Ram Bahadur Thapa · SMS', 'Approved by Anita Karki', 'Delivered', 'gray', '', 'Lalitpur'),
    ('9:10 am', 'Follow-up', 'Could not send a booking confirmation to Bishnu Rai · SMS', 'Auto, level 2 · the number did not answer', 'Failed', 'red', 'retry', 'Lalitpur'),
    ('8:20 am', 'Follow-up', 'Sent a booking confirmation to Nisha Pradhan · WhatsApp', 'Auto, level 2', 'Replied', 'gray', '', 'Lalitpur'),
    ('8:14 am', 'Follow-up', 'Handed Maya Shrestha to front desk as urgent · WhatsApp', 'Rule: urgent words (“still bleeding”)', 'Anita took over', 'gray', '', 'Lalitpur'),
    ('8:05 am', 'Follow-up', 'Marked Rajan Shakya’s 9:30 am visit confirmed · SMS', 'Rule: YES confirms · reply “Yes. Can I come at 5 instead?”', 'Confirmed', 'gray', 'undo', 'Lalitpur'),
    ('7:40 am', 'Follow-up', 'Handed Kiran Basnet to front desk · SMS', 'Rule: asks to move the visit', 'Needs a person', 'gray', '', 'Lalitpur'),
    ('7:40 am', 'Follow-up', 'Sent a booking confirmation to Asha Tamang · Viber', 'Auto, level 2', 'Replied', 'gray', '', 'Lalitpur'),
]
ROWS_YDAY = [
    ('6:00 pm', 'Follow-up', 'Flagged 3 visits not confirmed by 6:00 pm', 'Rule · sent to Home → Needs you', 'Sent to front desk', 'gray', '', 'Lalitpur'),
    ('5:12 pm', 'Follow-up', 'Marked Sunita Gurung’s visit confirmed · Viber', 'Rule: YES confirms · reply “No”', 'Undone by Anita', 'red', '', 'Lalitpur'),
    ('4:30 pm', 'Scribe', 'Drafted the note for Gita Adhikari’s root canal', 'Dr. Ritu Joshi signed it at 4:52 pm', 'Signed', 'green', '', 'Lalitpur'),
]
OW_EXTRA = [
    ('9:12 am', 'Follow-up', 'Sent a booking confirmation to Manoj Thapa · Viber', 'Auto, level 2', 'Read', 'gray', '', 'Baneshwor'),
    ('8:41 am', 'Follow-up', 'Handed Nirmala KC to Kamala Shrestha · Viber', 'Rule: complaint', 'Kamala took over', 'gray', '', 'Baneshwor'),
]


def act_table(groups, branch_col=False, actions=True):
    cols = ['Time', 'Agent'] + (['Branch'] if branch_col else []) + ['What happened', 'How', 'Outcome', '']
    head_ = ''.join(f'<th scope="col" style="text-align: left; padding: 8px 12px; font-size: 12px; font-weight: 600; color: var(--text2); white-space: nowrap">{c}</th>' for c in cols)
    body = []
    for label, rows in groups:
        body.append(f'<tr><th colspan="{len(cols)}" scope="rowgroup" style="text-align: left; padding: 14px 12px 6px; font-size: 12px; font-weight: 600; color: var(--text2)">{label}</th></tr>')
        for t, a, what, how, out, tone, act, br in rows:
            if not actions:
                act = ''
            btns = {'retry': btn('Retry', 'neutral', 28) + btn('Call', 'plain', 28, 'phone'), 'undo': btn('Undo', 'neutral', 28), '': ''}[act]
            bc = f'<td style="padding: 10px 12px; color: var(--text2)">{br}</td>' if branch_col else ''
            body.append(f'<tr style="border-top: 1px solid var(--line)"><td style="padding: 10px 12px; color: var(--text2); white-space: nowrap; font-variant-numeric: tabular-nums">{t}</td>'
                        f'<td style="padding: 10px 12px">{ag(a)}</td>{bc}<td style="padding: 10px 12px; font-weight: 500">{what}</td>'
                        f'<td style="padding: 10px 12px; color: var(--text2); font-size: 12px">{how}</td><td style="padding: 10px 12px">{badge(out, tone)}</td>'
                        f'<td style="padding: 10px 12px; white-space: nowrap; text-align: right">{btns}</td></tr>')
    return f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{head_}</tr></thead><tbody>{"".join(body)}</tbody></table>'


def act_filters(role):
    exp = btn('Export', 'neutral', 32) if role in (MG, OW) else ''
    br = dd('All branches') if role in (OW, RO) else ''
    return (f'<div style="display: flex; flex-wrap: wrap; align-items: center; gap: 8px">{search("Search a patient or an action")}'
            f'{pill("All", True)}{pill("Needs a look · 3")}{pill("Undone · 2")}{pill("Failed · 1")}{dd("All agents")}{br}{dd("Today and yesterday")}'
            f'<span style="margin-left: auto"></span>{exp}</div>')


def act_summary(where='Lalitpur', n='128', look='3'):
    return (f'<div style="display: flex; flex-wrap: wrap; gap: 6px 16px; color: var(--text2)"><span><strong style="color: var(--text)">Today at {where}:</strong> {n} actions</span>'
            f'<span>· 124 went through</span><span>· {look} need a look</span><span>· 1 failed to send</span></div>')


def review_card():
    bar = meter(40, 'Weekly review progress')
    return card(chip('Weekly review') + small('Due Friday 27 Nov') + meta_time('4 of 10 done'),
                'Check 10 conversations the agents handled on their own',
                p2('Picked at random from this week at Lalitpur. Mark anything wrong: it joins the agent’s test set, and the next version must get it right before it ships.') + bar,
                btn('Continue the review') + btn('Skip this week', 'plain'))


def activity_normal(role):
    sub = {FD: 'Everything the agents did at Lalitpur, and what you can undo.', MG: 'Everything the agents did at Lalitpur. Undo, retry, export.',
           OW: 'Everything the agents did at both branches.', RO: 'Everything the agents did at both branches.'}[role]
    allb = role in (OW, RO)
    groups = [('Today', (OW_EXTRA[:1] + ROWS_TODAY[:2] + OW_EXTRA[1:] + ROWS_TODAY[2:]) if allb else ROWS_TODAY), ('Yesterday', ROWS_YDAY)]
    tbl = box('', act_table(groups, branch_col=allb, actions=role != RO), pad='4px 8px 8px')
    parts = (review_card() if role == MG else '') + act_filters(role) + act_summary('both branches' if allb else 'Lalitpur', '214' if allb else '128') + tbl
    right = chip('View only') if role == RO else ''
    return b('Agents activity', role, 'Normal' + (' (view only)' if role == RO else ' (all branches)' if role == OW else ''), head(role, 'Activity', sub, right) + parts)


def activity_empty():
    inner = (head(FD, 'Activity', 'Everything the agents did at Lalitpur, and what you can undo.') + act_filters(FD).replace(pill('All', True), pill('All')).replace(pill('Failed · 1'), pill('Failed · 0', True))
             + box('', centre('check', 'green', 'Nothing failed today or yesterday', 'Every message the agents sent went through. Clear the filter to see all 128 actions.', btn('Clear the filter', 'neutral')), pad='8px 20px'))
    return b('Agents activity', FD, 'Empty (filter has no results)', inner)


def activity_loading():
    inner = head(FD, 'Activity', 'Everything the agents did at Lalitpur, and what you can undo.') + act_filters(FD) + skel_rows(10)
    return b('Agents activity', FD, 'Loading', inner)


def activity_error():
    inner = (head(FD, 'Activity', 'Everything the agents did at Lalitpur, and what you can undo.') + act_filters(FD)
             + error_box('Activity did not load', 'The agents are still working, and Undo still works from Home and Inbox. This is a connection problem on our side.'))
    return b('Agents activity', FD, 'Error', inner)


def activity_paused():
    rows = [('9:05 am', 'Follow-up', 'Sent a booking confirmation to Gopal Shrestha · SMS', 'Fixed template, level 2', 'Delivered', 'gray', '', 'Lalitpur'),
            ('8:40 am', 'Follow-up', 'Agents paused: the AI service stopped responding', 'System · level 1 drafts are held', 'Paused', 'red', '', 'Lalitpur')] + ROWS_TODAY[3:]
    tbl = box('', act_table([('Today', rows), ('Yesterday', ROWS_YDAY)]), pad='4px 8px 8px')
    inner = head(FD, 'Activity', 'Everything the agents did at Lalitpur, and what you can undo.', chip('Paused', 'yellow')) + act_filters(FD) + tbl
    return b('Agents activity', FD, 'Agents paused', inner, banner_ai(), 11)


def activity_review():
    conv = (f'<div style="display: flex; flex-direction: column; gap: 10px; padding: 16px; border-radius: 12px; background: var(--body)">'
            + msg_agent('Namaste Nisha ji, your cleaning at Bright Smile Lalitpur is booked for today at 11:30 am with Dr. Joshi. Reply YES to confirm.', 'Follow-up agent', '8:20 am · Read')
            + msg_in('Thank you, see you at 11:30.', '8:31 am')
            + event('Rule “YES confirms” did not fire: no YES. The agent marked it confirmed from the meaning of the reply.', 'spark', True)
            + '</div>')
    opts = ''.join(f'<button type="button" style="height: 32px; padding: 0 12px; border-radius: 9999px; border: 1px solid rgba(0,0,0,0.16); background: transparent; font-size: 12px; font-weight: 500">{r}</button>'
                   for r in ['Wrong information', 'Tone', 'Should have handed off', 'Wrong patient or time', 'Other'])
    drawer = (f'<div style="position: absolute; inset: 0; background: rgba(0,0,0,0.24)">'
              f'<aside role="dialog" aria-modal="true" aria-labelledby="rv" style="position: absolute; top: 0; right: 0; bottom: 0; width: 520px; box-sizing: border-box; padding: 24px; background: var(--card); display: flex; flex-direction: column; gap: 18px; box-shadow: -8px 0 32px rgba(0,0,0,0.14)">'
              f'<div style="display: flex; align-items: center; gap: 8px">{chip("Weekly review")}{small("5 of 10")}<span style="margin-left: auto">{iconbtn("x", "Close")}</span></div>'
              f'<h2 id="rv" style="margin: 0; font-size: 20px; font-weight: 600; line-height: 1.3">Booking confirmation for Nisha Pradhan</h2>'
              f'{small("WhatsApp · today · handled by the Follow-up agent on its own (level 2)")}{conv}'
              f'<section style="display: flex; flex-direction: column; gap: 10px"><h3 style="margin: 0; font-size: 14px; font-weight: 600">Was this right?</h3>'
              f'<div style="display: flex; gap: 8px">{btn("Looks right")}{btn("Something was wrong", "neutral")}</div>'
              f'{small("If something was wrong, say what:")}<div style="display: flex; flex-wrap: wrap; gap: 8px">{opts}</div></section>'
              f'<div style="margin-top: auto; display: flex; align-items: center; gap: 8px">{small("Wrong answers join the test set. Nothing is sent to the patient from here.")}<span style="margin-left: auto"></span>{btn("Next", "neutral")}</div></aside></div>')
    inner = head(MG, 'Activity', 'Everything the agents did at Lalitpur. Undo, retry, export.') + review_card() + act_filters(MG) + act_summary() + box('', act_table([('Today', ROWS_TODAY), ('Yesterday', ROWS_YDAY)]), pad='4px 8px 8px')
    return board('Agents activity · Manager · Weekly review · P2 · new', MG, 6, page(inner), active='Agents', h=1000, cover=drawer)


# ================================================================ CLINIC BRAIN

def subtabs(sel, q=2):
    return (f'<div role="tablist" style="display: flex; gap: 4px">'
            + ''.join(f'<button type="button" role="tab" aria-selected="{"true" if t == sel else "false"}" style="height: 32px; padding: 0 12px; border-radius: 10px; border: 0; '
                      f'background: {"var(--neutral)" if t == sel else "transparent"}; color: {"var(--text)" if t == sel else "var(--text2)"}; font-weight: 500">{t} <span style="color: var(--text2)">{n}</span></button>'
                      for t, n in (('Teaching queue', q), ('Facts', 86)))
            + '</div>')


def textarea(text, rows_h=72, placeholder=False):
    col = '#6a6a6a' if placeholder else 'var(--text)'
    return (f'<div role="textbox" aria-multiline="true" style="min-height: {rows_h}px; box-sizing: border-box; padding: 10px 12px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16); background: var(--card); color: {col}; line-height: 1.55">{text}</div>')


def q_parking(state='normal'):
    draft = (f'<div style="display: flex; flex-direction: column; gap: 8px; padding: 14px 16px; border-radius: 12px; background: var(--agent-muted)">'
             f'<div style="display: flex; align-items: center; gap: 8px">{ag("Follow-up agent drafted")}{small("from the clinic brain")}</div>'
             f'<div>Yes, parking is free for patients in the basement of our building. Enter from the side lane next to Himalayan Bank.</div>'
             f'<div style="font-size: 12px; color: var(--text2)">Based on “Directions to Lalitpur” (Suresh Bhandari, 12 Oct), which mentions the basement entrance. <strong style="color: var(--on-agent-muted)">It does not say parking is free: please check that part.</strong></div></div>'
             if state != 'paused' else
             f'<div style="display: flex; flex-direction: column; gap: 6px">{small("No draft: agents are paused. Write the answer yourself.")}{textarea("Write the answer patients will get", 72, True)}</div>')
    who = ''.join(f'<span style="display: inline-flex; align-items: center; gap: 6px">{avatar(i, 24)}{n}</span>' for i, n in (('NP', 'Nisha Pradhan'), ('DR', 'Dipesh Rai'), ('LT', 'Laxmi Tamang')))
    acts = (btn('Approve and send to 3 patients') + btn('Edit', 'neutral') + btn('Not ours to answer', 'plain')) if state != 'paused' else btn('Send to 3 patients', disabled=True) + btn('Not ours to answer', 'plain')
    body = (f'<div style="display: flex; flex-wrap: wrap; gap: 8px 16px; align-items: center">{small("Waiting for the answer:")}{who}</div>'
            f'{small("The agent told them: “Let me check with the team and get back to you.” · first asked Thu 19 Nov")}{draft}'
            f'<label style="display: flex; align-items: center; gap: 8px"><span style="width: 16px; height: 16px; border-radius: 4px; background: #1b1b1b; color: #fff; display: inline-flex; align-items: center; justify-content: center">{svg("check", 12, 3)}</span>Save as a fact under Hours and location, so agents answer it next time</label>')
    return card(chip('Asked by 3 patients') + chip('Not clinical') + meta_time('3 days waiting'), '“Is parking free at the Lalitpur branch?”', body, acts)


def q_eat(state='normal'):
    if state == 'sent':
        body = (f'{small("Asked by Gopal Shrestha · WhatsApp · yesterday 4:10 pm · the agent told him a clinician will confirm")}'
                f'<div style="padding: 12px 14px; border-radius: 12px; background: var(--body)">Yes, eat as usual, then brush your teeth before you come. — answer written by Anita Karki</div>'
                f'<div style="display: flex; align-items: center; gap: 8px">{chip("Waiting for Dr. Ritu Joshi", "yellow")}{small("On her Home since 10:12 am. No agent sends it until she approves.")}</div>')
        return card(chip('Asked by 1 patient') + chip('Clinical', 'red') + meta_time('Sent for approval'), '“Can I eat before a cleaning?”', body, btn('Remind Dr. Joshi', 'neutral') + btn('Call Gopal instead', 'plain', icon='phone'))
    body = (f'{small("Asked by Gopal Shrestha · WhatsApp · yesterday 4:10 pm · the agent told him a clinician will confirm")}'
            f'{p2("This is a clinical question. Front desk can write the answer; a practitioner approves it before any agent sends it.")}'
            + textarea('Yes, eat as usual, then brush your teeth before you come.')
            + f'<div style="display: flex; align-items: center; gap: 8px">{small("Approver:")}{dd("Dr. Ritu Joshi (his practitioner)")}</div>')
    return card(chip('Asked by 1 patient') + chip('Clinical', 'red') + meta_time('1 day waiting'), '“Can I eat before a cleaning?”', body, btn('Send to Dr. Joshi for approval') + btn('Not ours to answer', 'plain'))


def brain_right():
    return (side_card('How agents use the brain', [kv2('Cited this week', '342 times'),
                                                   kv2('Most used', 'Opening hours 88 · Prices 71 · Directions 40'),
                                                   kv2('Learned this month', '9 answers from staff · 6 saved as facts')])
            + side_card('Rules', [p2('Agents only say what is in the brain, and cite the entry they used.'),
                                  p2('Clinical answers are approved by a practitioner before any agent sends them.'),
                                  p2('Prices come from Settings → Services and update by themselves.')]))


def brain_queue(state='normal'):
    sub = 'What the agents know about Bright Smile, and the questions they could not answer.'
    top = banner_ai() if state == 'paused' else ''
    items = q_parking(state) + (q_eat('sent') if state == 'sent' else q_eat())
    inner = head(FD, 'Clinic brain', sub, chip('Paused', 'yellow') if state == 'paused' else '') + subtabs('Teaching queue') + two_col(items, brain_right())
    st = {'normal': 'Teaching queue', 'paused': 'Agents paused', 'sent': 'Clinical answer sent for approval'}[state]
    return b('Agents clinic brain', FD, st, inner, top, 11 if state == 'paused' else None)


def brain_empty():
    inner = (head(FD, 'Clinic brain', 'What the agents know about Bright Smile, and the questions they could not answer.') + subtabs('Teaching queue', 0)
             + two_col(box('', centre('check', 'green', 'No questions waiting', 'When a patient asks something the brain can’t answer, the agent tells them it will check, and the question appears here.'), pad='8px 20px'), brain_right()))
    return b('Agents clinic brain', FD, 'Empty', inner)


def brain_loading():
    inner = head(FD, 'Clinic brain', 'What the agents know about Bright Smile, and the questions they could not answer.') + subtabs('Teaching queue') + two_col(skel_box(220, '45%') + skel_box(180, '45%'), skel_box(110, '50%') + skel_box(110, '50%'))
    return b('Agents clinic brain', FD, 'Loading', inner)


def brain_error():
    inner = (head(FD, 'Clinic brain', 'What the agents know about Bright Smile, and the questions they could not answer.') + subtabs('Teaching queue')
             + two_col(error_box('The teaching queue did not load', 'Agents keep answering from the facts they have, and keep telling patients they will check the rest.'), brain_right()))
    return b('Agents clinic brain', FD, 'Error', inner)


FACTS = [
    ('Opening hours, Lalitpur', 'Sunday to Friday, 9:00 am to 6:00 pm. Closed on Saturday.', 'Hours and location', 'Suresh Bhandari', '12 Oct', '61', ('Approved', 'green')),
    ('Directions to Lalitpur', 'Pulchowk, next to Himalayan Bank. Basement entrance from the side lane.', 'Hours and location', 'Suresh Bhandari', '12 Oct', '40', ('Approved', 'green')),
    ('Braces, metal', 'NPR 85,000. Consultation NPR 1,000, taken off the total if treatment goes ahead.', 'Prices', 'From Services', 'Synced daily', '14', ('From Settings', 'gray')),
    ('Scaling and polishing', 'NPR 2,500, about 45 minutes.', 'Prices', 'From Services', 'Synced daily', '33', ('From Settings', 'gray')),
    ('Ways to pay', 'Cash, Fonepay QR and card at the counter.', 'Payments', 'Suresh Bhandari', '2 Aug', '9', ('Check it: 112 days', 'yellow')),
    ('Cancelling a visit', 'Tell us 24 hours before. There is no fee.', 'Policies', 'Dr. Anil Sharma', '5 Jul', '6', ('Check it: 140 days', 'yellow')),
    ('Discounts', 'Agents never offer a discount. They pass the question to the team.', 'Policies', 'Dr. Anil Sharma', '1 Oct', '4', ('Approved', 'green')),
    ('After an extraction', 'No hot drinks or spitting for 24 hours. Bite on the gauze for 30 minutes. Call if bleeding continues after 2 hours.', 'Aftercare', 'Dr. Anil Sharma', '3 Oct', '18', ('Clinical · approved', 'green')),
]


def facts_table():
    cols = ['Fact', 'Owner', 'Checked', 'Used this week', 'Status', '']
    h = ''.join(f'<th scope="col" style="text-align: left; padding: 8px 12px; font-size: 12px; font-weight: 600; color: var(--text2); white-space: nowrap">{c}</th>' for c in cols)
    rows = ''.join(
        f'<tr style="border-top: 1px solid var(--line)"><td style="padding: 12px; max-width: 420px"><div style="font-weight: 600">{t}</div><div style="color: var(--text2)">{x}</div>{small(cat)}</td>'
        f'<td style="padding: 12px; white-space: nowrap">{o}</td><td style="padding: 12px; white-space: nowrap; color: var(--text2)">{d}</td>'
        f'<td style="padding: 12px; font-variant-numeric: tabular-nums">{u}</td><td style="padding: 12px">{badge(*st) if st[1] != "yellow" else chip(st[0], "yellow")}</td>'
        f'<td style="padding: 12px; text-align: right">{btn("Edit", "plain", 28) if o != "From Services" else small("Edit in Services")}</td></tr>'
        for t, x, cat, o, d, u, st in FACTS)
    return f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{h}</tr></thead><tbody>{rows}</tbody></table>'


def cats():
    items = [('All facts', 86, True), ('Hours and location', 6, False), ('Prices', 32, False), ('Payments', 5, False), ('Policies', 7, False),
             ('Services and preparation', 18, False), ('Aftercare', 11, False), ('Common questions', 7, False)]
    return box('', ''.join(f'<a href="#" style="display: flex; justify-content: space-between; padding: 8px 10px; border-radius: 10px; text-decoration: none; '
                           f'background: {"var(--neutral)" if on else "transparent"}; font-weight: {600 if on else 500}">{n}<span style="color: var(--text2); font-weight: 500">{c}</span></a>'
                           for n, c, on in items), pad='8px', gap=2)


def brain_facts(role=MG, cover=''):
    stale = (f'<div role="status" style="display: flex; align-items: center; gap: 12px; padding: 12px 16px; border-radius: 12px; background: #fae19e; color: #4b3900">'
             f'<span style="flex: 1 1 auto"><strong>4 facts haven’t been checked in 90 days.</strong> Agents still use them. Check they are still true.</span>{btn("Review the 4", "neutral", 32)}</div>')
    tools = (f'<div style="display: flex; align-items: center; gap: 8px">{search("Search facts")}<span style="margin-left: auto"></span>'
             f'{btn("Add from a document", "neutral", 32)}{btn("Add a fact", "primary", 32)}</div>')
    main = stale + tools + box('', facts_table(), pad='4px 8px 8px')
    grid = (f'<div style="display: grid; grid-template-columns: 220px minmax(0, 1fr); gap: 24px; align-items: start">{cats()}'
            f'<div style="display: flex; flex-direction: column; gap: 16px; min-width: 0">{main}</div></div>')
    inner = head(role, 'Clinic brain', 'What the agents know about Bright Smile, and the questions they could not answer.') + subtabs('Facts') + grid
    return board(f'Agents clinic brain · {TITLE[role]} · Facts · P2 · new', role, BADGE[role], page(inner), active='Agents', h=1000, cover=cover)


def brain_edit():
    def radio_row(on, label):
        return (f'<label style="display: flex; align-items: center; gap: 8px"><span style="width: 18px; height: 18px; border-radius: 9999px; box-sizing: border-box; border: 2px solid {"#1b1b1b" if on else "#6a6a6a"}; position: relative">'
                f'{"<span style=&quot;position: absolute; inset: 3px; border-radius: 9999px; background: #1b1b1b&quot;></span>" if False else ""}'
                f'{chr(10)}</span>{label}</label>').replace(chr(10), '<span style="position: absolute; inset: 3px; border-radius: 9999px; background: #1b1b1b"></span>' if on else '')
    body = (field('Fact', inputbox('Ways to pay'))
            + field('What agents may tell patients', textarea('Cash, Fonepay QR, eSewa and card at the counter. Payment links by message are coming soon.', 64),
                    'Write it the way you would say it to a patient. Agents translate it.')
            + f'<div style="display: grid; grid-template-columns: 1fr 1fr; gap: 16px">{field("Category", inputbox("Payments"))}{field("Owner", inputbox("Suresh Bhandari"))}</div>'
            + field('Clinical?', f'<div style="display: flex; gap: 20px">{radio_row(True, "No")}{radio_row(False, "Yes: a practitioner approves it")}</div>')
            + f'<div style="padding: 12px 14px; border-radius: 12px; background: var(--body)">{small("Used 9 times this week, last by the Follow-up agent to answer Laxmi Tamang at 8:47 am. Saving marks it checked today.")}</div>')
    return brain_facts(MG, dialog('Edit a fact', body, btn('Cancel', 'plain') + btn('Save and mark checked'), 600)).replace(
        'Agents clinic brain · Manager · Facts · P2 · new', 'Agents clinic brain · Manager · Edit a fact · P2 · new')


# ================================================================ USAGE AND BUDGET

DAILY = [55, 62, 71, 66, 48, 30, 74, 80, 69, 72, 77, 52, 34, 70, 81, 76, 73, 79, 78, 56, 107, 110]  # 1..22 Nov, sums to 1,520


def spend_chart(scale_to=None):
    vals = DAILY if not scale_to else [round(v * scale_to) for v in DAILY]
    W, H, L, B = 700, 170, 40, 24
    bw = (W - L - 10) / 30
    top = max(160, max(vals) * 1.1)
    bars = []
    for i, v in enumerate(vals):
        x = L + i * bw + 2
        h = v / top * (H - B - 10)
        bars.append(f'<rect x="{x:.1f}" y="{H - B - h:.1f}" width="{bw - 4:.1f}" height="{h:.1f}" rx="2" fill="#1b1b1b"></rect>')
    for d in (1, 8, 15, 22, 30):
        bars.append(f'<text x="{L + (d - 1) * bw + bw / 2:.1f}" y="{H - 6}" text-anchor="middle" font-size="11" fill="#474747">{d} Nov</text>')
    pace = 4000 / 30
    py = H - B - pace / top * (H - B - 10)
    line = (f'<line x1="{L}" x2="{W}" y1="{py:.1f}" y2="{py:.1f}" stroke="#6a6a6a" stroke-dasharray="4 4"></line>'
            f'<text x="{L - 4}" y="{py + 4:.1f}" text-anchor="end" font-size="11" fill="#474747">133</text>')
    svgc = (f'<svg role="img" aria-label="AI spend per day in November, NPR. Most days between 30 and 85, under the budget pace of 133 a day." width="100%" viewBox="0 0 {W} {H}" style="display: block">{line}{"".join(bars)}</svg>')
    legend = (f'<div style="display: flex; gap: 16px; font-size: 12px; color: var(--text2)"><span style="display: inline-flex; align-items: center; gap: 6px"><span style="width: 10px; height: 10px; border-radius: 2px; background: #1b1b1b"></span>AI spend per day, NPR</span>'
              f'<span style="display: inline-flex; align-items: center; gap: 6px"><span style="width: 14px; border-top: 1px dashed #6a6a6a"></span>Budget pace: NPR 133 a day</span></div>')
    return box('AI spend per day, November', svgc + legend, small('Both branches'))


def usage_tiles(state='normal'):
    spent = {'normal': ('1,520', '38%', 'green', 'of NPR 4,000 this month'), 'warn': ('3,280', '82%', 'gray', 'of NPR 4,000 this month'),
             'used': ('4,000', '100%', 'red', 'Used up on 22 Nov')}[state]
    fc = {'normal': ('2,070', 'by 30 Nov', 'green', 'About half the budget at this pace'),
          'warn': ('4,000', 'on 27 Nov', 'red', 'At this pace the budget runs out on 27 Nov'),
          'used': ('—', 'until 1 Dec', 'gray', 'Follow-up drafts wait; the Scribe keeps working')}[state]
    return (f'<div style="display: flex; gap: 12px">'
            + tile('AI spent, NPR', spent[0], spent[1], spent[2], spent[3])
            + tile('Forecast for November, NPR', fc[0], fc[1], fc[2], fc[3])
            + tile('Cost per confirmed visit, NPR', '3.10', 'Follow-up', 'gray', 'AI and messages, 360 confirmed this month')
            + tile('Visits kept from no-shows', '≈ 23', '≈ NPR 69,000', 'green', 'Estimate: no-shows fell 4.5 pts on 512 visits, average visit NPR 3,000')
            + '</div>')


def agent_costs():
    cols = ['Agent', 'AI', 'Messages', 'Total', 'Per outcome', 'When the budget is used up']
    h = ''.join(f'<th scope="col" style="text-align: left; padding: 8px 12px; font-size: 12px; font-weight: 600; color: var(--text2); white-space: nowrap">{c}</th>' for c in cols)
    rows = [('Follow-up agent', 'NPR 610', 'NPR 504 · 420 SMS', 'NPR 1,114', 'NPR 3.10 per confirmed visit', 'Drafts wait. Fixed templates still send.'),
            ('Scribe', 'NPR 910', '—', 'NPR 910', 'NPR 43 per consultation', 'Keeps working: a budget never blocks patient care.')]
    body = ''.join(f'<tr style="border-top: 1px solid var(--line)"><td style="padding: 12px">{ag(a)}</td>'
                   + ''.join(f'<td style="padding: 12px; font-variant-numeric: tabular-nums{"; color: var(--text2)" if i == 4 else "; white-space: nowrap" if i < 3 else ""}">{v}</td>' for i, v in enumerate(r))
                   + '</tr>' for a, *r in rows)
    note = small('WhatsApp and Viber messages are billed by the provider per conversation; SMS at NPR 1.20 each. Messages are not part of the AI budget.')
    return box('By agent, this month', f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{h}</tr></thead><tbody>{body}</tbody></table>{note}', pad='16px 8px 12px', gap=8).replace(
        '<div style="display: flex; align-items: center; gap: 8px"><h2', '<div style="display: flex; align-items: center; gap: 8px; padding: 0 12px"><h2', 1)


def budget_card(role, state='normal'):
    rows = [kv2('Monthly AI budget', 'NPR 4,000 · set by Dr. Anil Sharma on 25 Oct'),
            kv2('Warning', 'At 80%, to the owner and managers, on Home'),
            kv2('When it is used up', 'Follow-up drafts wait until 1 Dec or until it is raised. Confirmations and replies on fixed templates still send. The Scribe keeps working.'),
            kv2('By branch', 'Lalitpur NPR 1,010 · Baneshwor NPR 510')]
    f = ''
    if role == OW:
        f = btn('Raise budget' if state != 'normal' else 'Change budget', 'primary' if state != 'normal' else 'neutral', 32)
    elif role == MG:
        f = btn('Ask Dr. Sharma to raise it', 'neutral', 32) if state != 'normal' else small('Dr. Anil Sharma sets the budget.')
    return side_card('Budget', rows, f'<div>{f}</div>' if f else '')


def usage(role, state='normal'):
    sub = 'What the agents cost, what they bring back, and the monthly limit.'
    top = ''
    n = None
    if state == 'warn':
        top = banner('82% of November’s AI budget is used.', 'At this pace it runs out on 27 Nov. Agents keep working until then.', 'Raise budget' if role == OW else 'Ask Dr. Sharma')
    if state == 'used':
        top = banner('Agents are paused.', 'The AI budget for November is used up. Confirmations and reply-to-confirm still send from fixed templates; the Scribe keeps working.', '')
        top = top.replace('<a href="#" style="flex: 0 0 auto; white-space: nowrap; color: #4b3900; font-weight: 600"></a>', btn('Raise budget', 'primary', 32) if role == OW else '<a href="#" style="color: #4b3900; font-weight: 600">Ask Dr. Sharma to raise it</a>')
        n = 16
    scale = {'normal': None, 'warn': 2.16, 'used': 2.63}[state]
    left = usage_tiles(state) + spend_chart(scale) + agent_costs()
    right = budget_card(role, state) + side_card('What is measured', [p2('AI cost per call to the model, per agent and branch, from day one.'),
                                                                     p2('Message cost from the provider’s bill, per channel.'),
                                                                     p2('“Visits kept” compares no-shows with the 4 weeks before the agent. It is an estimate.')])
    rh = chip('View only') if role == RO else (chip('Paused', 'yellow') if state == 'used' else '')
    inner = head(role, 'Usage and budget', sub, rh) + two_col(left, right)
    st = {'normal': 'Normal', 'warn': 'Warning at 80%', 'used': 'Budget used up'}[state]
    if role == RO:
        st = 'Normal (view only)'
    return b('Agents usage and budget', role, st, inner, top, n)


def usage_empty():
    body = centre('agents', 'gray', 'AI is off for Bright Smile', 'There is nothing to spend yet. When you turn AI on, you set a monthly budget first, and every agent’s cost shows here from day one.',
                  btn('Review and turn on AI'))
    inner = head(OW, 'Usage and budget', 'What the agents cost, what they bring back, and the monthly limit.') + box('', body, pad='16px 20px')
    return b('Agents usage and budget', OW, 'Empty (AI off)', inner)


def usage_loading():
    inner = head(OW, 'Usage and budget', 'What the agents cost, what they bring back, and the monthly limit.') + two_col(skel_tiles() + skel_box(170) + skel_box(110), skel_box(180, '40%') + skel_box(110, '50%'))
    return b('Agents usage and budget', OW, 'Loading', inner)


def usage_error():
    left = usage_tiles() + error_box('The daily chart did not load', 'The totals above are up to date. The budget still applies.') + agent_costs()
    inner = head(OW, 'Usage and budget', 'What the agents cost, what they bring back, and the monthly limit.') + two_col(left, budget_card(OW))
    return b('Agents usage and budget', OW, 'Error (chart)', inner)


BOARDS = [
    ('AgentsActivityFrontDeskNormal', '', lambda: activity_normal(FD)), ('AgentsActivityFrontDeskEmpty', '', activity_empty),
    ('AgentsActivityFrontDeskLoading', '', activity_loading), ('AgentsActivityFrontDeskError', '', activity_error),
    ('AgentsActivityFrontDeskPaused', '', activity_paused),
    ('AgentsActivityManagerNormal', '', lambda: activity_normal(MG)), ('AgentsActivityManagerReview', '', activity_review),
    ('AgentsActivityOwnerNormal', '', lambda: activity_normal(OW)), ('AgentsActivityReadOnlyNormal', '', lambda: activity_normal(RO)),
    ('AgentsBrainFrontDeskQueue', '', lambda: brain_queue()), ('AgentsBrainFrontDeskEmpty', '', brain_empty),
    ('AgentsBrainFrontDeskLoading', '', brain_loading), ('AgentsBrainFrontDeskError', '', brain_error),
    ('AgentsBrainFrontDeskPaused', '', lambda: brain_queue('paused')), ('AgentsBrainFrontDeskSent', '', lambda: brain_queue('sent')),
    ('AgentsBrainManagerFacts', '', lambda: brain_facts(MG)), ('AgentsBrainManagerEdit', '', brain_edit),
    ('AgentsUsageOwnerNormal', '', lambda: usage(OW)), ('AgentsUsageOwnerEmpty', '', usage_empty), ('AgentsUsageOwnerLoading', '', usage_loading),
    ('AgentsUsageOwnerError', '', usage_error), ('AgentsUsageOwnerWarn', '', lambda: usage(OW, 'warn')), ('AgentsUsageOwnerUsed', '', lambda: usage(OW, 'used')),
    ('AgentsUsageManagerNormal', '', lambda: usage(MG)), ('AgentsUsageManagerUsed', '', lambda: usage(MG, 'used')),
    ('AgentsUsageReadOnlyNormal', '', lambda: usage(RO)),
]

# Phone boards for the owner: Agents (overview, Follow-up agent, usage and budget) and More / Settings (channels, AI and privacy).
from phone import *


def ptile(label, value, change, tone, base):
    b = chip(change, tone) if change else ''
    return (f'<div style="min-width: 0; padding: 14px; border-radius: 12px; background: var(--card); border: 1px solid var(--line); display: flex; flex-direction: column; gap: 4px">'
            f'<div style="color: var(--text2); font-size: 12px; font-weight: 500">{label}</div>'
            f'<div style="display: flex; align-items: baseline; gap: 6px; flex-wrap: wrap"><span style="font-size: 24px; font-weight: 600; font-variant-numeric: tabular-nums; line-height: 1.1">{value}</span>{b}</div>'
            f'<div style="color: var(--text2); font-size: 12px">{base}</div></div>')


def tiles2(items):
    return f'<div style="display: grid; grid-template-columns: 1fr 1fr; gap: 8px">{"".join(ptile(*t) for t in items)}</div>'


def subnav(items, sel):
    out = ''.join(f'<a href="#"{" aria-current=\"page\"" if t == sel else ""} style="flex: 0 0 auto; height: 44px; display: inline-flex; align-items: center; text-decoration: none; white-space: nowrap; '
                  f'font-weight: {600 if t == sel else 500}; color: {"var(--text)" if t == sel else "var(--text2)"}; border-bottom: 2px solid {"#1b1b1b" if t == sel else "transparent"}">{t}</a>' for t in items)
    return f'<nav aria-label="Agents sections" style="display: flex; gap: 20px; overflow: hidden; border-bottom: 1px solid var(--line); margin: 0 -16px; padding: 0 16px">{out}</nav>'


AG_TABS = ['Agents', 'Activity', 'Clinic brain', 'Usage and budget']


def ag_head(sub, sel='Agents', right=''):
    r = f'<span style="margin-left: auto">{right}</span>' if right else ''
    return (f'<div style="display: flex; flex-direction: column; gap: 12px"><div style="display: flex; align-items: center; gap: 8px"><h1 style="margin: 0; font-size: 24px; font-weight: 600">Agents</h1>{r}</div>'
            f'<p style="margin: 0; color: var(--text2); font-size: 15px">{sub}</p>{subnav(AG_TABS, sel)}</div>')


def mark(size=40):
    return (f'<span style="flex: 0 0 {size}px; height: {size}px; border-radius: 12px; background: var(--agent-muted); color: var(--on-agent-muted); display: flex; align-items: center; justify-content: center">{svg("spark", 20, 1.8)}</span>')


def agent_card(name, what, status, tone, level, metrics, foot, action='Open'):
    m = ''.join(f'<div style="display: flex; justify-content: space-between; gap: 12px; padding: 8px 0; border-top: 1px solid var(--line)"><span style="color: var(--text2); font-size: 14px">{k}</span>'
                f'<span style="text-align: right"><span style="font-weight: 600; font-variant-numeric: tabular-nums">{v}</span> <span style="color: var(--text2); font-size: 12px">{n}</span></span></div>' for k, v, n in metrics)
    return (f'<article style="border-radius: 12px; border: 1px solid var(--line); background: var(--card); padding: 16px; display: flex; flex-direction: column; gap: 10px">'
            f'<div style="display: flex; gap: 12px; align-items: center">{mark()}<div style="flex: 1 1 auto; min-width: 0"><h2 style="margin: 0; font-size: 17px; font-weight: 700">{name}</h2>'
            f'<div style="color: var(--text2); font-size: 14px">{what}</div></div></div>'
            f'<div style="display: flex; gap: 6px; flex-wrap: wrap">{chip(status, tone)}{level}</div>'
            + (f'<div>{m}</div>' if metrics else '')
            + f'<div style="color: var(--text2); font-size: 14px">{foot}</div>{pbtn(action, "neutral", True)}</article>')


FU = 'Confirmations, reminders, reply to confirm, aftercare check-ins'
SC = 'Recording to note in the consultation; the practitioner signs'


def fu(state='normal'):
    if state == 'off':
        return agent_card('Follow-up agent', FU, 'Off', 'gray', '', [], 'Confirmations and reminders are sent by hand until it is on.')
    st, tone = ('On at both branches', 'green') if state == 'normal' else ('Paused', 'yellow')
    met = [('Confirmed before the visit', '80%', 'was 61%'), ('No-shows', '6.2%', 'was 11.1%'), ('Drafts waiting', '23', 'on Home')]
    foot = '1 suggestion: let it send day-before reminders on its own' if state == 'normal' else 'Paused: confirmations still send from fixed templates; drafts wait'
    return agent_card('Follow-up agent', FU, st, tone, chip('Levels 1–2'), met, foot)


def sc(state='normal'):
    if state == 'off':
        return agent_card('Scribe', SC, 'Off', 'gray', '', [], 'Turned on per practitioner, once AI is on for the clinic.')
    met = [('Notes signed the same day', '18 of 21', 'this week'), ('Draft kept unedited', '64%', 'of note text'), ('Consultations recorded', '21', 'this week')]
    foot = ('Dr. Anil Sharma and Dr. Ritu Joshi · always level 1: the practitioner signs' if state == 'normal' else
            'Keeps working when the budget is used up: a budget never blocks patient care')
    return agent_card('Scribe', SC, 'On for 2 practitioners', 'green', chip('Level 1 · Draft'), met, foot)


def budget_side(paused=False, err=False):
    if err:
        return pcentre('alert', 'red', 'Usage did not load', 'The budget still applies. Agents keep working.', pbtn('Try again', 'neutral', True))
    pct = 100 if paused else 38
    used = 'NPR 4,000 of NPR 4,000' if paused else 'NPR 1,520 of NPR 4,000'
    bar = (f'<div role="progressbar" aria-valuenow="{pct}" aria-valuemin="0" aria-valuemax="100" aria-label="AI budget used" style="height: 8px; border-radius: 9999px; background: #e2e2e2; overflow: hidden">'
           f'<div style="width: {pct}%; height: 100%; background: {"#8a5a00" if pct >= 80 else "#1b1b1b"}"></div></div>')
    return (f'<article style="border-radius: 12px; border: 1px solid var(--line); background: var(--card); padding: 16px; display: flex; flex-direction: column; gap: 10px">'
            f'<h2 style="margin: 0; font-size: 17px; font-weight: 700">AI budget this month</h2><div style="display: flex; justify-content: space-between"><span>{used}</span><span style="color: var(--text2)">{pct}%</span></div>{bar}'
            f'<div style="color: var(--text2); font-size: 14px">Resets 1 Dec</div>{pbtn("Raise budget" if paused else "Change budget", "primary" if paused else "neutral", True)}</article>')


def brain_limits():
    return (f'<article style="border-radius: 12px; border: 1px solid var(--line); background: var(--card); padding: 16px; display: flex; flex-direction: column; gap: 8px">'
            f'<h2 style="margin: 0; font-size: 17px; font-weight: 700">Clinic brain</h2><p style="margin: 0; font-size: 15px"><strong>2 questions</strong> are waiting in the teaching queue.</p>'
            f'<div style="color: var(--text2); font-size: 14px">86 facts the agents use · last changed 20 Nov by Suresh</div>{pbtn("Open the teaching queue", "neutral", True)}</article>'
            f'<article style="border-radius: 12px; border: 1px solid var(--line); background: var(--card); padding: 16px; display: flex; flex-direction: column; gap: 8px">'
            f'<h2 style="margin: 0; font-size: 17px; font-weight: 700">Limits</h2><div style="font-size: 15px">Highest levels: Follow-up 2 · Scribe 1 (always)</div>'
            f'<div style="color: var(--text2); font-size: 14px">Set by you</div>{pbtn("Change limits", "neutral", True)}</article>')


TILES = [('Handled by agents', '43%', '+9 pts', 'green', 'Confirmations, reminders and replies this week'), ('Actions this week', '1,038', '', 'gray', 'Sent, confirmed, flagged or drafted'),
         ('Waiting for approval', '23', 'on Home', 'gray', 'Reminder and aftercare drafts'), ('Undone by staff', '3', 'of 1,038', 'gray', 'All joined the test set')]
SUB = 'The agents working at Bright Smile, both branches.'


def overview(state='normal'):
    ban = ''
    if state == 'normal':
        body = ag_head(SUB) + tiles2(TILES) + fu() + sc() + budget_side() + brain_limits()
    elif state == 'paused':
        ban = pbanner('Agents are paused.', 'The AI budget for November is used up. Confirmations and reply-to-confirm still send from fixed templates.', 'Raise budget')
        body = ag_head(SUB, right=chip('Paused', 'yellow')) + tiles2(TILES) + fu('paused') + sc('budget') + budget_side(True) + brain_limits()
    elif state == 'error':
        body = ag_head(SUB) + tiles2(TILES) + fu() + sc() + budget_side(err=True) + brain_limits()
    elif state == 'empty':
        intro = pcard(chip('AI is off'), '', 'Turn on AI for Bright Smile', 'AI is off for Bright Smile, so no agent can work yet. Turning it on is a decision for the owner.', '',
                      'Review and turn on AI', ('Read what agents can do',))
        body = ag_head(SUB) + intro + fu('off') + sc('off')
    elif state == 'loading':
        body = ag_head(SUB) + f'<div style="display: grid; grid-template-columns: 1fr 1fr; gap: 8px">{"".join(skel_card(96) for _ in range(4))}</div>' + skel_card(220) + skel_card(220)
    st = {'normal': 'Normal', 'paused': 'Agents paused (budget)', 'error': 'Error (budget)', 'empty': 'Empty (AI off)', 'loading': 'Loading'}[state]
    return pboard(f'Agents overview · Owner · {st} · Phone · P2 · new', OWN, body, 'Agents', ban)


PLAYBOOKS = [('Booking confirmation', 'When a booking is made', 'Patient’s channel, then SMS', '2', '96 sent', True),
             ('Day-before reminder', '1 day before, 9:00 am', 'WhatsApp → Viber → SMS', '1', '88 drafted · 86 approved', True),
             ('Reply to confirm', 'Patient replies YES or NO', 'Same channel', '2', '61 confirmed · 4 cancelled', True),
             ('Not confirmed by 6:00 pm', 'No reply by 6:00 pm the day before', 'To front desk on Home', 'rule', '9 flagged', True),
             ('Aftercare check-in', 'Day after an extraction or root canal', 'WhatsApp → SMS', '1', '12 drafted · 12 approved', True),
             ('Review request', 'Day after a completed visit', 'Email', '2', 'Off', False)]


def level_chip(l):
    if l == 'rule':
        return chip('Rule')
    return chip(f'Level {l} · ' + ('Draft' if l == '1' else 'Auto by rule'))


def follow_up():
    head = (f'<div style="display: flex; flex-direction: column; gap: 10px"><a href="#" style="font-size: 14px; color: var(--text2); display: inline-flex; align-items: center; min-height: 32px">Agents</a>'
            f'<div style="display: flex; gap: 12px; align-items: center">{mark(44)}<div style="flex: 1 1 auto"><h1 style="margin: 0; font-size: 24px; font-weight: 600">Follow-up agent</h1>'
            f'<div style="color: var(--text2); font-size: 14px">{FU}</div></div></div>'
            f'<div style="display: flex; align-items: center; gap: 12px; padding: 12px 16px; border-radius: 12px; background: var(--card); border: 1px solid var(--line)">'
            f'<span style="flex: 1 1 auto; font-weight: 500">On at both branches</span>'
            f'<button type="button" role="switch" aria-checked="true" aria-label="Follow-up agent on or off" style="position: relative; width: 52px; height: 32px; border-radius: 9999px; border: 0; padding: 0; background: var(--accent)">'
            f'<span style="position: absolute; top: 3px; left: 23px; width: 26px; height: 26px; border-radius: 9999px; background: #ffffff"></span></button></div></div>')
    t = tiles2([('Confirmed before the visit', '80%', '+19 pts', 'green', 'Before the agent: 61%'), ('No-shows', '6.2%', '−4.9 pts', 'green', 'Before the agent: 11.1%'),
                ('Drafts waiting', '23', 'on Home', 'gray', 'Reminders and aftercare'), ('Cost per confirmed visit', 'NPR 3.10', '', 'gray', 'AI and messages')])
    rows = []
    for name, when, chans, lvl, last, on in PLAYBOOKS:
        rows.append(f'<span style="flex: 1 1 auto; min-width: 0"><span style="display: block; font-weight: 600">{name}</span>'
                    f'<span style="display: block; color: var(--text2); font-size: 14px">{when} · {chans}</span>'
                    f'<span style="display: flex; gap: 6px; flex-wrap: wrap; margin-top: 6px">{level_chip(lvl) if on else chip("Off")}<span style="color: var(--text2); font-size: 12px">{last}</span></span></span>{svg("chev", 18, 2)}')
    pbs = section('Playbooks', f'<div style="color: var(--text2); font-size: 14px; margin-top: -6px">Shown for both branches · managers edit at their branch</div>{plist(rows)}')
    sug = pcard(chip('Suggestion', 'agent'), '', 'Let it send day-before reminders on its own?',
                '86 of the last 88 reminder drafts were approved unchanged. At level 2 it sends them from the approved template, and still hands off anything unusual.', '',
                'Move to level 2', ('Not now',))
    lim = (f'<article style="border-radius: 12px; border: 1px solid var(--line); background: var(--card); padding: 16px; display: flex; flex-direction: column; gap: 8px">'
           f'<h2 style="margin: 0; font-size: 17px; font-weight: 700">Autonomy</h2><div style="font-size: 15px">Highest level allowed: 2 · Auto by rule</div>'
           f'<div style="color: var(--text2); font-size: 14px">Level 3 (conversations) is not available for this agent. Set by you.</div>{pbtn("Change limits", "neutral", True)}</article>')
    body = head + t + sug + pbs + lim + link('Activity log')
    return pboard('Agents · Owner · Normal · Phone · P2 · new', OWN, body, 'Agents')


def usage():
    t = tiles2([('AI spent, NPR', '1,520', '38%', 'green', 'of NPR 4,000 this month'), ('Forecast for November', '2,070', 'by 30 Nov', 'green', 'About half the budget at this pace'),
                ('Cost per confirmed visit', '3.10', 'NPR', 'gray', '360 confirmed this month'), ('Visits kept', '≈ 23', '≈ NPR 69,000', 'green', 'Estimate against the 4 weeks before')])
    rows = [f'<span style="flex: 1 1 auto"><span style="display: block">{chip(a, "agent")}</span><span style="display: block; margin-top: 6px; font-size: 14px">{d}</span>'
            f'<span style="display: block; color: var(--text2); font-size: 12px; margin-top: 2px">{w}</span></span><span style="font-weight: 600; font-variant-numeric: tabular-nums; white-space: nowrap">{v}</span>'
            for a, d, w, v in (('Follow-up agent', 'AI NPR 610 · messages NPR 504 (420 SMS)', 'When the budget is used up: drafts wait, fixed templates still send.', 'NPR 1,114'),
                               ('Scribe', 'AI NPR 910 · NPR 43 per consultation', 'Keeps working: a budget never blocks patient care.', 'NPR 910'))]
    by = section('By agent, this month', plist(rows) + '<div style="color: var(--text2); font-size: 12px">Messages are billed by the provider and are not part of the AI budget.</div>')
    budget = (f'<article style="border-radius: 12px; border: 1px solid var(--line); background: var(--card); padding: 16px; display: flex; flex-direction: column; gap: 8px">'
              f'<h2 style="margin: 0; font-size: 17px; font-weight: 700">Budget</h2>'
              + ''.join(f'<div style="display: flex; flex-direction: column; gap: 2px; padding: 6px 0; border-top: 1px solid var(--line)"><span style="color: var(--text2); font-size: 12px">{k}</span><span style="font-size: 15px">{v}</span></div>'
                        for k, v in (('Monthly AI budget', 'NPR 4,000 · set by you on 25 Oct'), ('Warning', 'At 80%, to you and the managers, on Home'),
                                     ('When it is used up', 'Follow-up drafts wait until 1 Dec or until it is raised. The Scribe keeps working.'), ('By branch', 'Lalitpur NPR 1,010 · Baneshwor NPR 510')))
              + f'{pbtn("Change budget", "neutral", True)}</article>')
    body = ag_head('What the agents cost, what they bring back, and the monthly limit.', 'Usage and budget') + t + by + budget
    return pboard('Agents usage and budget · Owner · Normal · Phone · P2 · new', OWN, body, 'Agents')


# ================================================================ MORE and SETTINGS

def more():
    def item(icon, name, note=''):
        n = f'<span style="display: block; color: var(--text2); font-size: 14px">{note}</span>' if note else ''
        return (f'<a href="#" style="display: flex; align-items: center; gap: 14px; padding: 12px 16px; min-height: 44px; text-decoration: none; color: var(--text); border-top: 1px solid var(--line)">'
                f'{svg(icon, 22, 1.8)}<span style="flex: 1 1 auto"><span style="display: block; font-weight: 500">{name}</span>{n}</span>{svg("chev", 18, 2)}</a>')
    areas = item('patients', 'Patients') + item('money', 'Money', 'NPR 20,500 collected today') + item('team', 'Team') + item('reports', 'Reports')
    sett = item('settings', 'Settings', 'Clinic, channels, AI and privacy, audit log')
    acct = (f'<div style="display: flex; align-items: center; gap: 12px; padding: 16px; border-radius: 12px; background: var(--card); border: 1px solid var(--line)">'
            f'<span style="flex: 0 0 44px; height: 44px; border-radius: 9999px; background: #e2e2e2; display: flex; align-items: center; justify-content: center; font-weight: 600">AS</span>'
            f'<span style="flex: 1 1 auto"><span style="display: block; font-weight: 600">Dr. Anil Sharma</span><span style="display: block; color: var(--text2); font-size: 14px">Owner · Bright Smile</span></span></div>')
    body = (f'<h1 style="margin: 0; font-size: 24px; font-weight: 600">More</h1>' + acct
            + f'<div style="margin: 0 -16px; background: var(--card); border-bottom: 1px solid var(--line)">{areas}</div>'
            + f'<div style="margin: 0 -16px; background: var(--card); border-bottom: 1px solid var(--line)">{sett}</div>'
            + pbtn('Sign out', 'neutral', True))
    return pboard('More · Owner · Normal · Phone · P2 · new', OWN, body, 'More')


def settings_index():
    groups = [('Clinic', ['Clinic and branches', 'Specialty pack', 'Resources', 'Services and prices']), ('Patients and messages', ['Channels']),
              ('Money', ['Payments']), ('People', ['People and roles']), ('Trust', ['AI and privacy', 'Audit log']), ('Account', ['Plan and billing'])]
    out = ''
    for g, items in groups:
        rows = ''.join(f'<a href="#" style="display: flex; align-items: center; padding: 0 16px; min-height: 48px; text-decoration: none; color: var(--text); border-top: 1px solid var(--line)">'
                       f'<span style="flex: 1 1 auto; font-weight: 500">{i}</span>{svg("chev", 18, 2)}</a>' for i in items)
        out += f'<div><div style="padding: 0 0 6px; font-size: 14px; color: var(--text2)">{g}</div><div style="margin: 0 -16px; background: var(--card); border-bottom: 1px solid var(--line)">{rows}</div></div>'
    body = f'<h1 style="margin: 0; font-size: 24px; font-weight: 600">Settings</h1>' + out
    return pboard('Settings · Owner · List · Phone · P2 · new', OWN, body, 'More', back='More', back_title='Settings')


def channels():
    def ch(name, st, tone, prov, detail, stats, act):
        s = f'<div style="color: var(--text2); font-size: 12px">{stats}</div>' if stats else ''
        p = f'<div style="color: var(--text2); font-size: 12px">{prov}</div>' if prov else ''
        a = pbtn(act, 'neutral', True, 'pause' if act == 'Pause' else None) if act else ''
        return (f'<article style="border-radius: 12px; border: 1px solid var(--line); background: var(--card); padding: 16px; display: flex; flex-direction: column; gap: 6px">'
                f'<div style="display: flex; align-items: center; gap: 8px"><span style="font-weight: 600">{name}</span>{chip(st, tone)}</div>{p}<div style="font-size: 15px">{detail}</div>{s}{a}</article>')
    tabs = subnav(['Channels', 'Templates', 'Sending rules', 'Consent'], 'Channels').replace('Agents sections', 'Channels sections')
    body = (f'<p style="margin: 0; color: var(--text2); font-size: 15px">How the clinic and its agents reach patients. Zunkiree connects each channel for you.</p>{tabs}'
            + ch('SMS', 'Connected', 'green', 'Aakash SMS · sends as “BrightSmile”', 'Booking confirmations, reminders and replies.', 'This month: 1,284 sent · 97.6% delivered · NPR 1.20 each', 'Pause')
            + ch('WhatsApp', 'Setting up', 'yellow', 'Bright Smile Dental · +977 980-1234567', 'Zunkiree applied on 18 Nov. Meta usually approves within 1 to 2 weeks. Until then, messages go by SMS.', '', '')
            + ch('Email', 'Connected', 'green', 'Resend · from hello@brightsmile.com.np', 'Receipts, and booking messages for patients with no mobile number.', 'This month: 212 sent · 99.1% delivered', 'Pause')
            + ch('Viber', 'Not connected', 'gray', '', 'Ask for it if many of your patients use Viber.', '', 'Ask for it')
            + ch('Messenger', 'Not connected', 'gray', '', 'For patients who write to your Facebook page.', '', 'Ask for it')
            + ch('Phone calls', 'Not available yet', 'gray', '', 'Arrives with the phone agent.', '', ''))
    return pboard('Settings channels · Owner · Normal · Phone · P2 · new', OWN, body, 'More', back='Settings', back_title='Channels')


def ai_privacy():
    def sw(on):
        return (f'<button type="button" role="switch" aria-checked="{"true" if on else "false"}" style="flex: 0 0 auto; position: relative; width: 52px; height: 32px; border-radius: 9999px; border: 0; padding: 0; background: {"var(--accent)" if on else "#c6c6c6"}">'
                f'<span style="position: absolute; top: 3px; left: {23 if on else 3}px; width: 26px; height: 26px; border-radius: 9999px; background: #ffffff"></span></button>')

    def card(title, inner):
        return f'<article style="border-radius: 12px; border: 1px solid var(--line); background: var(--card); padding: 16px; display: flex; flex-direction: column; gap: 10px"><h2 style="margin: 0; font-size: 17px; font-weight: 700">{title}</h2>{inner}</article>'

    def kv(k, v):
        return f'<div style="display: flex; flex-direction: column; gap: 2px; padding: 8px 0; border-top: 1px solid var(--line)"><span style="color: var(--text2); font-size: 12px">{k}</span><span style="font-size: 15px">{v}</span></div>'
    master = card('AI for Bright Smile', f'<div style="display: flex; gap: 12px; align-items: center"><div style="flex: 1 1 auto"><div style="font-weight: 600">AI is on</div><div style="color: var(--text2); font-size: 14px">Turned on by you on 15 Oct</div></div>{sw(True)}</div>'
                  '<div style="color: var(--text2); font-size: 14px">Turning it off pauses the agents and the Scribe straight away. Confirmations on fixed templates still send.</div>')
    uses = card('What uses AI', ''.join(f'<div style="display: flex; gap: 12px; align-items: flex-start; padding: 10px 0; border-top: 1px solid var(--line)"><div style="flex: 1 1 auto">{chip(n, "agent")}<div style="font-size: 15px; margin-top: 6px">{w}</div>'
                                        f'<div style="color: var(--text2); font-size: 14px">{g}</div></div>{sw(True)}</div>'
                                        for n, w, g in (('Scribe', 'Turns a consultation recording into a draft note, and reads x-ray images.', 'A practitioner reviews and signs every note.'),
                                                        ('Follow-up agent', 'Drafts reminders, aftercare check-ins and replies to confirm.', 'Sends only from approved templates and playbooks.'))))
    prov = card('AI providers', f'<div style="display: flex; align-items: center; gap: 8px"><span style="font-weight: 600">OpenAI</span>{chip("Working", "green")}</div>'
                + kv('Used for', 'Writing down recordings (whisper-1). Drafting notes, reading x-ray images and drafting messages (gpt-4o).')
                + kv('What it receives', 'Consultation audio, transcripts and images, and the message being drafted.') + kv('Where', 'United States')
                + kv('Kept by OpenAI', 'Up to 30 days for abuse checks, then deleted. Not used to train their models.'))
    told = card('What patients are told', kv('Recording a consultation', 'The practitioner asks the patient first. The note records that they agreed.')
                + kv('On every note', '“AI drafted, reviewed by Dr. Ritu Joshi”') + kv('Consultation recordings', 'Deleted 30 days after the note is signed') + pbtn('Edit wording', 'neutral', True))
    body = f'<p style="margin: 0; color: var(--text2); font-size: 15px">Which AI the clinic uses, what it sees, and what patients are told.</p>' + master + uses + prov + told
    return pboard('Settings AI and privacy · Owner · Normal · Phone · P2 · new', OWN, body, 'More', back='Settings', back_title='AI and privacy')


BOARDS = [
    ('PhoneAgentsOwnerNormal', '', lambda: overview()), ('PhoneAgentsOwnerEmpty', '', lambda: overview('empty')), ('PhoneAgentsOwnerLoading', '', lambda: overview('loading')),
    ('PhoneAgentsOwnerError', '', lambda: overview('error')), ('PhoneAgentsOwnerPaused', '', lambda: overview('paused')),
    ('PhoneAgentsOwnerFollowUp', '', follow_up), ('PhoneAgentsOwnerUsage', '', usage),
    ('PhoneMoreOwner', '', more), ('PhoneSettingsOwnerList', '', settings_index), ('PhoneSettingsOwnerChannels', '', channels), ('PhoneSettingsOwnerAI', '', ai_privacy),
]

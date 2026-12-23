# Settings boards (Phase 2): Channels (channels, templates, sending rules, consent) and AI and privacy.
# Decisions (Sadin, 2026-11-22): Zunkiree connects channels (no keys at the clinic); owner and managers edit templates and channel
# settings; AI and privacy names the providers. Front desk has no Settings (templates are picked in the Inbox composer).
from kit import *
ICON.update({'mvup': 'M12 19V5M6 11l6-6 6 6', 'mvdown': 'M12 5v14M6 13l6 6 6-6'})
from agents import (FD, PR, MG, OW, RO, page, box, badge, two_col, error_box, skel_box, skel_rows, side_card, kv2, centre, dialog,
                    field, inputbox, radio, switch)

TITLE = {FD: 'Front desk', MG: 'Manager', OW: 'Owner', RO: 'Read-only'}
BADGE = {FD: 6, MG: 6, OW: 9, RO: 0}

NAV = [('Clinic', ['Clinic and branches', 'Specialty pack', 'Resources', 'Services and prices']),
       ('Patients and messages', ['Channels']),
       ('Money', ['Payments']),
       ('People', ['People and roles']),
       ('Trust', ['AI and privacy', 'Audit log']),
       ('Account', ['Plan and billing'])]


def b(screen, role, state, inner, top='', cover='', badge_n=None):
    n = BADGE[role] if badge_n is None else badge_n
    return board(f'{screen} · {TITLE[role]} · {state} · P2 · new', role, n, page(inner, top), cover=cover, active='Settings', h=1000)


def setnav(sel, role):
    out = []
    for g, items in NAV:
        links = []
        for it in items:
            if it == 'Plan and billing' and role != OW:
                continue
            on = it == sel
            cur = ' aria-current="page"' if on else ''
            links.append(f'<a href="#"{cur} style="display: flex; align-items: center; height: 32px; padding: 0 10px; border-radius: 10px; text-decoration: none; '
                         f'font-weight: {600 if on else 500}; background: {"var(--neutral)" if on else "transparent"}; color: {"var(--text)" if on else "var(--text2)"}">{it}</a>')
        if links:
            out.append(f'<div style="display: flex; flex-direction: column; gap: 2px"><div style="padding: 0 10px 4px; font-size: 12px; color: var(--text2)">{g}</div>{"".join(links)}</div>')
    return f'<nav aria-label="Settings sections" style="flex: 0 0 200px; display: flex; flex-direction: column; gap: 16px">{"".join(out)}</nav>'


def subtabs(items, sel):
    out = []
    for t in items:
        on = t == sel
        cur = ' aria-current="page"' if on else ''
        out.append(f'<a href="#"{cur} style="height: 36px; display: inline-flex; align-items: center; padding: 0 2px; text-decoration: none; '
                   f'font-weight: {600 if on else 500}; color: {"var(--text)" if on else "var(--text2)"}; border-bottom: 2px solid {"#1b1b1b" if on else "transparent"}">{t}</a>')
    return f'<nav aria-label="Channels sections" style="display: flex; gap: 24px; border-bottom: 1px solid var(--line)">{"".join(out)}</nav>'


def head(title, sub, right='', tabs=''):
    return (f'<header style="display: flex; flex-direction: column; gap: 16px"><div style="display: flex; align-items: center; gap: 12px">'
            f'<div style="flex: 1 1 auto; min-width: 0"><h1 style="margin: 0; font-size: 24px; font-weight: 600; line-height: 1.25">{title}</h1>'
            f'<div style="color: var(--text2)">{sub}</div></div><div style="display: flex; align-items: center; gap: 8px">{right}</div></div>{tabs}</header>')


def shell(sel, role, content):
    return (f'<div style="display: flex; gap: 32px; align-items: flex-start; flex: 0 0 auto">{setnav(sel, role)}'
            f'<div style="flex: 1 1 auto; min-width: 0; display: flex; flex-direction: column; gap: 24px">{content}</div></div>')


def settings_title():
    return '<h2 style="position: absolute; width: 1px; height: 1px; overflow: hidden; clip: rect(0 0 0 0); margin: 0">Settings</h2>'


def vonly():
    return chip('View only')


def tick(text):
    return (f'<div style="display: flex; align-items: center; gap: 8px; padding: 10px 14px; border-radius: 10px; background: #bce0bb; color: #00490b" role="status">'
            f'{svg("check", 16, 2)}<span style="flex: 1 1 auto">{text}</span><a href="#" style="color: #00490b; font-weight: 600">Undo</a></div>')


# ================================================================ CHANNELS

CH_SUB = 'How the clinic and its agents reach patients. Zunkiree connects each channel for you; you choose how they are used.'
CH_TABS = ['Channels', 'Templates', 'Sending rules', 'Consent']

CHANNELS = [
    # icon, name, provider line, status, tone, detail, stats, can_pause
    ('phone', 'SMS', 'Aakash SMS · sends as “BrightSmile”', 'Connected', 'green',
     'Booking confirmations, reminders and replies. Patients reply by SMS too.', 'This month: 1,284 sent · 97.6% delivered · NPR 1.20 each', True),
    ('inbox', 'WhatsApp', 'Bright Smile Dental · +977 980-1234567', 'Setting up', 'yellow',
     'Zunkiree applied for this WhatsApp Business number on 18 Nov. Meta usually approves within 1 to 2 weeks. Until then, messages go by SMS.', '', False),
    ('template', 'Email', 'Resend · from hello@brightsmile.com.np', 'Connected', 'green',
     'Receipts, and booking messages for patients who have no mobile number.', 'This month: 212 sent · 99.1% delivered', True),
    ('inbox', 'Viber', 'Not connected', 'Not connected', 'gray', 'Ask for it if many of your patients use Viber.', '', False),
    ('inbox', 'Messenger', 'Not connected', 'Not connected', 'gray', 'For patients who write to your Facebook page.', '', False),
    ('phone', 'Phone calls', 'Not available yet', 'Not available yet', 'gray', 'Arrives with the phone agent. Zunkiree will talk to you before it starts.', '', False),
]


def ch_row(c, role, state='normal', first=False):
    icon, name, prov, st, tone, detail, stats, can_pause = c
    if state == 'smsdown' and name == 'SMS':
        st, tone = 'Not sending', 'red'
        stats = 'Not accepted by Aakash SMS since 10:40 am · 23 messages waiting'
    if state == 'paused' and name == 'SMS':
        st, tone = 'Paused', 'yellow'
        stats = 'Paused by Suresh Bhandari at 2:15 pm · 14 messages waiting'
    acts = ''
    edit = role in (MG, OW)
    if edit and can_pause:
        if state == 'paused' and name == 'SMS':
            acts = btn('Resume', 'primary', 32)
        else:
            acts = btn('Pause', 'neutral', 32, 'pause')
    elif edit and st == 'Not connected':
        acts = btn('Ask for it', 'neutral', 32)
    if name in ('SMS', 'Email', 'WhatsApp') and st not in ('Not connected',):
        acts += '<a href="#" style="font-weight: 500; white-space: nowrap">' + 'Details' + '</a>'
    ic = (f'<span style="flex: 0 0 36px; height: 36px; border-radius: 10px; background: var(--neutral); display: flex; align-items: center; justify-content: center">{svg(icon, 18, 1.8)}</span>')
    s = f'<div style="color: var(--text2); font-size: 12px; font-variant-numeric: tabular-nums">{stats}</div>' if stats else ''
    border = '' if first else 'border-top: 1px solid var(--line); '
    return (f'<div style="{border}display: flex; gap: 14px; padding: 16px 0; align-items: flex-start">{ic}'
            f'<div style="flex: 1 1 auto; min-width: 0; display: flex; flex-direction: column; gap: 4px">'
            f'<div style="display: flex; align-items: center; gap: 8px; flex-wrap: wrap"><span style="font-weight: 600">{name}</span>{chip(st, tone)}</div>'
            + (f'<div style="color: var(--text2); font-size: 12px">{prov}</div>' if st not in ("Not connected", "Not available yet") else '')
            + f'<div>{detail}</div>{s}</div>'
            f'<div style="flex: 0 0 auto; display: flex; align-items: center; gap: 12px">{acts}</div></div>')


def ch_side(role):
    who = 'Owner and managers change channels, templates and rules. Front desk pick templates in the Inbox.'
    rows = [kv2('Order to try', '1. WhatsApp (when it is ready) · 2. SMS'),
            kv2('If not delivered', 'Try the next channel after 10 minutes. A patient never gets the same message twice.'),
            kv2('Quiet hours', '8:00 pm to 8:00 am. Messages wait until 8:00 am.')]
    link = '<a href="#" style="font-weight: 500">Change sending rules</a>' if role in (MG, OW) else ''
    return (side_card('Sending rules', rows, link)
            + side_card('Who connects channels', [p2('Zunkiree sets up each channel and holds the provider accounts, so no passwords or keys are kept at the clinic.'),
                                                 p2(who)]))


def channels(role, state='normal', cover=''):
    right = vonly() if role == RO else btn('Ask for a channel', 'neutral', 36)
    rows = ''.join(ch_row(c, role, state, i == 0) for i, c in enumerate(CHANNELS))
    left = box('', rows, pad='4px 20px')
    top = ''
    if state == 'smsdown':
        top = banner('SMS is not sending.', 'Aakash SMS has not accepted messages since 10:40 am. 23 messages are waiting and go out as soon as it is back. Zunkiree has been told and is on it.', 'View waiting messages')
    if state == 'paused':
        top = banner('SMS is paused.', 'Nothing goes out by SMS until someone resumes it. 14 messages are waiting. STOP replies are still recorded.', 'Resume')
    inner = settings_title() + shell('Channels', role, head('Channels', CH_SUB, right, subtabs(CH_TABS, 'Channels')) + two_col(left, ch_side(role)))
    st = {'normal': 'Normal', 'smsdown': 'Error (SMS not sending)', 'paused': 'Paused'}[state]
    if role == RO:
        st = 'Normal (view only)'
    if cover:
        st = cover[0]
        return b('Settings channels', role, st, inner, top, cover[1])
    return b('Settings channels', role, st, inner, top)


def channels_empty():
    body = centre('inbox', 'gray', 'No channels yet',
                  'Zunkiree connects SMS for every new clinic. Ask for it here and we will confirm the start date with you. Until a channel is connected, agents cannot message patients.',
                  btn('Ask for SMS') + btn('Ask for another channel', 'neutral'))
    rows = [kv2('Order to try', 'Set once a channel is connected'), kv2('Quiet hours', '8:00 pm to 8:00 am (the default)')]
    inner = settings_title() + shell('Channels', OW, head('Channels', CH_SUB, '', subtabs(CH_TABS, 'Channels')) + two_col(box('', body, pad='16px 20px'), side_card('Sending rules', rows)))
    return b('Settings channels', OW, 'Empty (new clinic)', inner, badge_n=0)


def channels_loading():
    sk_rows = ''.join(f'<div style="display: flex; gap: 14px; padding: 16px 0; {"border-top: 1px solid var(--line)" if i else ""}">{sk("36px", 36, 10)}'
                      f'<div style="flex: 1 1 auto; display: flex; flex-direction: column; gap: 8px">{sk("30%", 14)}{sk("70%", 12)}{sk("45%", 12)}</div></div>' for i in range(5))
    inner = settings_title() + shell('Channels', MG, head('Channels', CH_SUB, '', subtabs(CH_TABS, 'Channels'))
                                     + two_col(box('', f'<div aria-busy="true">{sk_rows}</div>', pad='4px 20px'), skel_box(150, '50%') + skel_box(120, '60%')))
    return b('Settings channels', MG, 'Loading', inner)


def pause_dialog():
    body = (p2('Nothing goes out by SMS until someone resumes it: no confirmations, reminders or replies, from agents or from staff.')
            + '<div style="display: flex; flex-direction: column; gap: 6px">'
            + kv2('Waiting today', '14 messages, sent in order when SMS resumes')
            + kv2('Still works', 'Patients’ replies and STOP are still received and recorded. Email keeps sending.')
            + '</div>'
            + field('Why are you pausing it?', inputbox('<span style="color: #6a6a6a">For example: wrong clinic name in the sender</span>'), 'Shown on the Channels page and in the audit log.'))
    return ('Pause dialog', dialog('Pause SMS?', body, btn('Cancel', 'plain') + btn('Pause SMS')))


def ask_dialog():
    body = (p2('Zunkiree sets it up with you. We reply to Dr. Anil Sharma by email within one working day.')
            + '<div style="display: flex; flex-direction: column; gap: 8px">'
            + radio(True, 'Viber', 'A Viber business sender for Bright Smile')
            + radio(False, 'Messenger', 'Replies to messages on your Facebook page')
            + radio(False, 'WhatsApp', 'Already being set up (applied 18 Nov)', disabled=True)
            + radio(False, 'Another SMS sender name', 'For example, one per branch')
            + '</div>'
            + field('Anything we should know?', '<div style="min-height: 64px; box-sizing: border-box; padding: 10px 12px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16); color: #6a6a6a">Optional</div>'))
    return ('Ask for a channel dialog', dialog('Ask for a channel', body, btn('Cancel', 'plain') + btn('Send request'), width=560))


def frontdesk_noaccess():
    body = centre('lock', 'gray', 'Settings are for owners and managers',
                  'Ask Suresh Bhandari or Dr. Anil Sharma if something needs changing. You can pick message templates in the Inbox when you write to a patient.',
                  btn('Go to Home') + btn('Open Inbox', 'neutral'))
    inner = f'<div style="flex: 1 1 auto; display: flex; align-items: center; justify-content: center">{box("", body, pad="24px 32px")}</div>'
    return board('Settings channels · Front desk · No permission · P2 · new', FD, 6, page(inner), active='', h=1000)


# ---------------------------------------------------------------- templates

TPL = [
    # name, purpose, langs, used by, clinical, edited, status
    ('Booking confirmation', 'Service', 'English, नेपाली', 'Follow-up agent', '', '12 Nov · Suresh Bhandari', ''),
    ('Day-before reminder', 'Service', 'English, नेपाली', 'Follow-up agent', '', '12 Nov · Suresh Bhandari', ''),
    ('Booking moved', 'Service', 'English, नेपाली', 'Staff', '', '2 Nov · Suresh Bhandari', ''),
    ('Aftercare check-in', 'Service', 'English, नेपाली', 'Follow-up agent', 'Clinical', '3 Oct · Dr. Anil Sharma', ''),
    ('Payment received', 'Service', 'English', 'Staff · email', '', '28 Sep · Suresh Bhandari', ''),
    ('Six-month check-up', 'Marketing', 'English, नेपाली', 'Not used yet', '', '20 Nov · Suresh Bhandari', 'Needs marketing consent'),
]


def pills(sel):
    out = []
    for t in ['All 6', 'Service 5', 'Marketing 1']:
        on = t.startswith(sel)
        out.append(f'<button type="button" aria-pressed="{"true" if on else "false"}" style="height: 32px; padding: 0 12px; border-radius: 9999px; '
                   f'border: {"0" if on else "1px solid rgba(0,0,0,0.16)"}; background: {"#1b1b1b" if on else "transparent"}; color: {"#ffffff" if on else "var(--text)"}; font-size: 12px; font-weight: 500; white-space: nowrap">{t}</button>')
    return f'<div style="flex: 0 0 auto; display: flex; gap: 8px">{"".join(out)}</div>'


def tpl_table(sel=None):
    cols = ['Template', 'Kind', 'Languages', 'Used by', 'Last changed']
    h = ''.join(f'<th scope="col" style="text-align: left; padding: 8px 12px; font-size: 12px; font-weight: 600; color: var(--text2); white-space: nowrap">{c}</th>' for c in cols)
    body = ''
    for name, purpose, langs, used, clin, edited, status in TPL:
        on = name == sel
        kind = chip(purpose, 'gray') + (' ' + chip('Clinical', 'gray') if clin else '') + (' ' + chip(status, 'yellow') if status else '')
        u = chip('Follow-up agent', 'agent') if used == 'Follow-up agent' else f'<span style="color: var(--text2)">{used}</span>'
        body += (f'<tr style="border-top: 1px solid var(--line); background: {"var(--neutral)" if on else "transparent"}">'
                 f'<td style="padding: 12px"><a href="#" style="font-weight: 600; text-decoration: none">{name}</a></td>'
                 f'<td style="padding: 12px"><span style="display: inline-flex; gap: 4px; flex-wrap: wrap">{kind}</span></td>'
                 f'<td style="padding: 12px; font-family: \'Figtree\', \'Noto Sans Devanagari\', sans-serif">{langs}</td><td style="padding: 12px">{u}</td>'
                 f'<td style="padding: 12px; color: var(--text2); white-space: nowrap">{edited}</td></tr>')
    return f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{h}</tr></thead><tbody>{body}</tbody></table>'


def templates(role=MG, sel=None, cover=None, state='normal'):
    right = btn('New template', 'primary', 36) if role in (MG, OW) else vonly()
    note = small('Clinical templates are changed by a practitioner. A marketing template only goes to patients who said yes to marketing (0 so far).')
    tbl = box('', f'<div style="display: flex; align-items: center; gap: 12px; padding: 0 12px">{pills("All")}<span style="flex: 1 1 auto"></span>{note}</div>{tpl_table(sel)}', pad='16px 8px 8px', gap=8)
    if state == 'loading':
        tbl = box('', f'<div aria-busy="true" style="display: flex; flex-direction: column; gap: 14px; padding: 4px 12px">{sk("40%", 28, 9999)}' + ''.join(sk('100%', 20) for _ in range(6)) + '</div>', pad='16px 8px')
    inner = settings_title() + shell('Channels', role, head('Channels', CH_SUB, right, subtabs(CH_TABS, 'Templates')) + tbl)
    st = 'Loading' if state == 'loading' else 'List'
    if cover:
        return b('Settings templates', role, cover[0], inner, cover=cover[1])
    return b('Settings templates', role, st, inner)


def sms_parts(text):
    uni = any(ord(ch) > 127 for ch in text)
    n = len(text)
    if uni:
        return n, (1 if n <= 70 else -(-n // 67)), 70
    return n, (1 if n <= 160 else -(-n // 153)), 160


FIELDS = ['{patient_name}', '{treatment}', '{clinic}', '{branch}', '{date}', '{time}', '{clinic_phone}']


def field_chips():
    return '<div style="display: flex; flex-wrap: wrap; gap: 6px">' + ''.join(
        f'<button type="button" style="height: 28px; padding: 0 10px; border-radius: 9999px; border: 1px solid rgba(0,0,0,0.16); background: var(--card); font-size: 12px; font-family: ui-monospace, Menlo, monospace">{f}</button>' for f in FIELDS) + '</div>'


def hl(body):
    for f in FIELDS:
        body = body.replace(f, f'<span style="padding: 0 4px; border-radius: 6px; background: #e2e2e2; font-family: ui-monospace, Menlo, monospace; font-size: 13px">{f}</span>')
    return body


def sheet(title, inner, foot):
    return (f'<div style="position: absolute; inset: 0; background: rgba(0,0,0,0.32); display: flex; justify-content: flex-end">'
            f'<div role="dialog" aria-modal="true" aria-labelledby="sh" style="width: 600px; height: 100%; box-sizing: border-box; background: var(--card); display: flex; flex-direction: column; box-shadow: -8px 0 32px rgba(0,0,0,0.18)">'
            f'<div style="display: flex; align-items: center; gap: 8px; padding: 20px 24px; border-bottom: 1px solid var(--line)"><h2 id="sh" style="margin: 0; font-size: 20px; font-weight: 600; flex: 1 1 auto">{title}</h2>{iconbtn("x", "Close")}</div>'
            f'<div style="flex: 1 1 auto; overflow: hidden; padding: 20px 24px; display: flex; flex-direction: column; gap: 18px">{inner}</div>'
            f'<div style="display: flex; align-items: center; gap: 8px; padding: 16px 24px; border-top: 1px solid var(--line)">{foot}</div></div></div>')


def langtabs(sel):
    out = []
    for t in ['English', 'नेपाली']:
        on = t == sel
        out.append(f'<button type="button" aria-pressed="{"true" if on else "false"}" style="height: 32px; padding: 0 12px; border-radius: 10px; border: 0; '
                   f'background: {"var(--neutral)" if on else "transparent"}; font-weight: {600 if on else 500}; color: {"var(--text)" if on else "var(--text2)"}">{t}</button>')
    return f'<div role="group" aria-label="Language" style="display: flex; gap: 4px">{"".join(out)}</div>'


def tpl_edit(lang='English'):
    if lang == 'English':
        body = 'Hi {patient_name}, your {treatment} at {clinic} {branch} is on {date} at {time}. Reply YES to confirm, or call {clinic_phone} to change it.'
        prev = 'Hi Sita Gurung, your Scaling and polishing at Bright Smile Lalitpur is on 24 Nov at 10:30 am. Reply YES to confirm, or call 01-5550123 to change it.'
        fontcss = ''
    else:
        body = 'नमस्ते {patient_name}, {clinic} {branch} मा तपाईंको {treatment} {date} {time} बजे छ। पक्का गर्न YES लेखेर पठाउनुहोस्।'
        prev = 'नमस्ते सीता गुरुङ, ब्राइट स्माइल ललितपुर मा तपाईंको स्केलिङ २४ नोभेम्बर १०:३० बजे छ। पक्का गर्न YES लेखेर पठाउनुहोस्।'
        fontcss = "; font-family: 'Noto Sans Devanagari', 'Figtree', sans-serif; line-height: 1.6"
    n, parts, per = sms_parts(prev)
    cost = f'NPR {1.20 * parts:.2f}'
    if parts > 1:
        count = (f'<div style="display: flex; align-items: center; gap: 8px; flex-wrap: wrap">{chip(f"{parts} SMS parts", "yellow")}'
                 f'<span style="color: var(--text2); font-size: 12px">{n} characters with this patient’s details. Nepali fits 70 characters in one SMS, so this costs {cost} per message.</span></div>')
    else:
        count = f'<span style="color: var(--text2); font-size: 12px">{n} characters with this patient’s details · 1 SMS · {cost} per message</span>'
    ta = (f'<div role="textbox" aria-multiline="true" aria-label="Message, {lang}" style="min-height: 112px; box-sizing: border-box; padding: 12px; border-radius: 10px; border: 2px solid #1b1b1b; background: var(--card); line-height: 1.7{fontcss}">{hl(body)}</div>')
    inner = (field('Name', inputbox('Booking confirmation'))
             + field('Kind', '<div style="display: flex; gap: 8px">' + radio(True, 'Service', 'Confirmations, reminders, aftercare. Sent to patients who agreed to service messages.') + radio(False, 'Marketing', 'Offers and check-up invitations. Only to patients who said yes to marketing.') + '</div>')
             + f'<div style="display: flex; flex-direction: column; gap: 8px"><div style="display: flex; align-items: center; gap: 8px"><span style="font-weight: 600; flex: 1 1 auto">Message</span>{langtabs(lang)}</div>{ta}'
             + f'<div style="display: flex; flex-direction: column; gap: 6px"><span style="font-size: 12px; color: var(--text2)">Add a detail</span>{field_chips()}</div></div>'
             + f'<div style="display: flex; flex-direction: column; gap: 8px"><span style="font-weight: 600">Preview, for Sita Gurung’s visit</span>'
             + f'<div style="align-self: flex-start; max-width: 440px; padding: 10px 14px; border-radius: 14px 14px 14px 4px; background: #f1f1f1{fontcss}">{prev}</div>{count}</div>'
             + kv2('Used by', chip('Follow-up agent', 'agent') + ' for every new booking, and by staff from the Inbox'))
    foot = ('<span style="flex: 1 1 auto; color: var(--text2); font-size: 12px">Changes apply to messages not sent yet.</span>' + btn('Cancel', 'plain') + btn('Save template'))
    st = 'Edit (English)' if lang == 'English' else 'Edit (Nepali, 2 SMS parts)'
    return templates(MG, 'Booking confirmation', cover=(st, sheet('Booking confirmation', inner, foot)))


# ---------------------------------------------------------------- sending rules

def timebox(t):
    return f'<div style="width: 120px; box-sizing: border-box; height: 36px; display: flex; align-items: center; justify-content: space-between; padding: 0 12px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16); background: var(--card); font-variant-numeric: tabular-nums">{t}{svg("down", 14, 2)}</div>'


def order_row(n, name, note, tone_chip=''):
    return (f'<div style="display: flex; align-items: center; gap: 12px; padding: 10px 12px; border-radius: 10px; border: 1px solid var(--line); background: var(--card)">'
            f'<span style="flex: 0 0 24px; height: 24px; border-radius: 9999px; background: var(--neutral); display: flex; align-items: center; justify-content: center; font-size: 12px; font-weight: 600">{n}</span>'
            f'<span style="font-weight: 600">{name}</span>{tone_chip}<span style="flex: 1 1 auto; color: var(--text2); font-size: 12px">{note}</span>'
            f'{iconbtn("mvup", f"Move {name} up", 28) if n > 1 else ""}{iconbtn("mvdown", f"Move {name} down", 28) if n < 2 else ""}</div>')


def rules(role=MG, state='normal'):
    edit = role in (MG, OW)
    quiet = box('Quiet hours',
                p2('No patient gets a message at night. Times are Nepal time, for every branch.')
                + f'<div style="display: flex; align-items: flex-end; gap: 12px">{field("From", timebox("8:00 pm"))}{field("Until", timebox("8:00 am"))}</div>'
                + field('If a message is due during quiet hours', '<div style="display: flex; flex-direction: column; gap: 8px">'
                        + radio(True, 'Wait and send at 8:00 am', 'Reminders and confirmations go out first thing in the morning.')
                        + radio(False, 'Don’t send it', 'The agent skips it and notes it in Activity.') + '</div>')
                + small('Staff can still reply to a patient at night from the Inbox; they see a warning first.'))
    fallback = box('Order to try',
                   p2('Each message goes by the first channel the patient can receive. If it is not delivered, it moves to the next one.')
                   + '<div style="display: flex; flex-direction: column; gap: 8px">'
                   + order_row(1, 'WhatsApp', 'Skipped until it is connected', chip('Setting up', 'yellow'))
                   + order_row(2, 'SMS', 'Every patient with a Nepali mobile number')
                   + '</div>'
                   + f'<div style="display: flex; align-items: center; gap: 8px; flex-wrap: wrap"><span>Move to the next channel after</span>{timebox("10 minutes")}<span>without delivery</span></div>'
                   + small('A patient never gets the same message twice. Email is used only for receipts and for patients without a mobile number.'))
    save = ''
    if edit:
        save = f'<div style="display: flex; align-items: center; gap: 8px">{btn("Save changes", "primary", 36, disabled=True)}{small("Nothing changed yet." if state == "normal" else "All changes saved.")}</div>'
    top_line = tick('Saved. New messages follow these rules from now on.') if state == 'saved' else ''
    right = vonly() if not edit else ''
    content = head('Channels', CH_SUB, right, subtabs(CH_TABS, 'Sending rules')) + top_line + two_col(quiet + fallback + save,
        side_card('What these rules cover', [p2('Every message from an agent or from staff, on every channel.'),
                                             p2('Not covered: a patient’s own replies, and STOP confirmations, which always send.')]))
    inner = settings_title() + shell('Channels', role, content)
    st = {'normal': 'Normal', 'saved': 'Saved'}[state]
    return b('Settings sending rules', role, st, inner)


# ---------------------------------------------------------------- consent

def stat(n, label):
    return (f'<div style="flex: 1 1 0; min-width: 0; display: flex; flex-direction: column; gap: 2px; padding: 12px 14px; border-radius: 10px; background: #f1f1f1">'
            f'<span style="font-size: 20px; font-weight: 600; font-variant-numeric: tabular-nums">{n}</span><span style="color: var(--text2); font-size: 12px">{label}</span></div>')


def consent(role=MG, cover=None, off=False):
    edit = role in (MG, OW)
    sw = switch(not off, 'A booking phone counts as agreement to service messages', disabled=not edit)
    svc = box('Service messages',
              f'<div style="display: flex; gap: 12px; align-items: flex-start"><div style="flex: 1 1 auto"><div style="font-weight: 600">A phone number given when booking counts as agreement</div>'
              f'<div style="color: var(--text2)">Covers confirmations, reminders and aftercare by SMS. Patients can reply STOP at any time.</div></div>{sw}</div>'
              + (tick('Turned off. New bookings no longer count as agreement.') if off else '')
              + f'<div style="display: flex; gap: 8px">{stat("1,148", "Agreed")}{stat("34", "Not asked")}{stat("6", "Replied STOP")}</div>'
              + small('A legal review of this rule is still open. If it asks for a change, Zunkiree will tell you before anything changes for patients.'))
    mkt = box('Marketing messages',
              p2('Offers and check-up invitations need a patient’s clear yes. Front desk record it on the patient’s record, with where it came from: a form, a call or a message.')
              + f'<div style="display: flex; gap: 8px">{stat("0", "Agreed")}{stat("1,182", "Not asked")}{stat("6", "Replied STOP")}</div>')
    words = box('What patients see',
                kv2('On the booking page', '“We’ll send messages about your visit to this number. Reply STOP to stop them.”')
                + kv2('नेपालीमा', '<span style="font-family: \'Noto Sans Devanagari\', sans-serif; line-height: 1.6">“तपाईंको भेटबारे सन्देश यही नम्बरमा पठाइनेछ। रोक्न STOP लेखेर पठाउनुहोस्।”</span>')
                + kv2('Replies the system understands', 'STOP stops messages on that channel and sends one confirmation. START turns service messages back on.'),
                right=(btn('Edit wording', 'neutral', 32) if edit else ''))
    right = vonly() if not edit else ''
    content = head('Channels', CH_SUB, right, subtabs(CH_TABS, 'Consent')) + two_col(svc + mkt, words)
    inner = settings_title() + shell('Channels', role, content)
    st = 'Turned off' if off else 'Normal'
    if cover:
        return b('Settings consent', role, cover[0], inner, cover=cover[1])
    return b('Settings consent', role, st, inner)


def consent_off_dialog():
    body = (p2('From now on, a new booking no longer counts as agreement to service messages.')
            + '<div style="display: flex; flex-direction: column; gap: 6px">'
            + kv2('Patients who already agreed', '1,148 keep their agreement.')
            + kv2('New patients', 'The Follow-up agent cannot confirm their visits until front desk record their agreement. It hands them to the front desk instead.')
            + '</div>')
    return consent(MG, cover=('Turn off dialog', dialog('Stop counting booking phones as agreement?', body, btn('Cancel', 'plain') + btn('Turn off'))))


# ================================================================ AI AND PRIVACY

AI_SUB = 'Which AI the clinic uses, what it sees, and what patients are told.'


def use_row(name, what, on, guard, edit, first=False):
    border = '' if first else 'border-top: 1px solid var(--line); '
    return (f'<div style="{border}display: flex; gap: 14px; padding: 14px 0; align-items: flex-start">'
            f'<div style="flex: 1 1 auto; min-width: 0; display: flex; flex-direction: column; gap: 4px"><div>{chip(name, "agent")}</div><div>{what}</div>'
            f'<div style="color: var(--text2); font-size: 12px">{guard}</div></div>{switch(on, name + " on or off", disabled=not edit)}</div>')


def providers_table(state='normal'):
    st = chip('Not responding since 2:10 pm', 'red') if state == 'down' else chip('Working', 'green')
    def row(k, v):
        return (f'<div style="display: grid; grid-template-columns: 160px minmax(0, 1fr); gap: 16px; padding: 10px 0; border-top: 1px solid var(--line)">'
                f'<div style="color: var(--text2)">{k}</div><div>{v}</div></div>')
    body = (f'<div style="display: flex; align-items: center; gap: 8px"><span style="font-weight: 600">OpenAI</span>{st}</div>'
            + '<div>'
            + row('Used for', 'Writing down consultation recordings (whisper-1). Drafting notes, reading x-ray images and drafting messages (gpt-4o).')
            + row('What it receives', 'Consultation audio, transcripts and images, and the message being drafted. A patient’s name is sent only where the note or message needs it.')
            + row('Where', 'United States')
            + row('Kept by OpenAI', 'Up to 30 days for abuse checks, then deleted. Not used to train their models (OpenAI’s API terms).')
            + '</div>'
            + small('Messages to patients go through Aakash SMS and Resend (email). They see the message text and the phone number or email, nothing else. <a href="#" style="color: var(--text2)">See Channels</a>'))
    return box('AI providers', body)


def ai_main(role, on=True, state='normal'):
    edit = role == OW
    by = 'Turned on by Dr. Anil Sharma on 15 Oct' if on else 'Off. Nothing is sent to an AI provider.'
    master = box('AI for Bright Smile',
                 f'<div style="display: flex; gap: 12px; align-items: flex-start"><div style="flex: 1 1 auto"><div style="font-weight: 600">{"AI is on" if on else "AI is off"}</div>'
                 f'<div style="color: var(--text2)">{by}</div></div>{switch(on, "AI for the clinic", disabled=not edit)}</div>'
                 + small('Turning AI off pauses the agents and the Scribe straight away. Confirmations on fixed templates still send, and every screen keeps working.'))
    uses = box('What uses AI',
               use_row('Scribe', 'Turns a consultation recording into a draft note, and reads x-ray images.', on, 'A practitioner reviews and signs every note. Keeps working when the AI budget is used up.', edit and on, True)
               + use_row('Follow-up agent', 'Drafts reminders, aftercare check-ins and replies to confirm.', on, 'Sends only from approved templates and playbooks. Hands anything clinical to a person.', edit and on),
               right='<a href="#" style="font-weight: 500">Usage and budget</a>', pad='16px 20px 4px', gap=0)
    return master, uses


def ai_side(role):
    rows = [kv2('Recording a consultation', 'The practitioner asks the patient first. The note records that they agreed.'),
            kv2('नेपालीमा', '<span style="font-family: \'Noto Sans Devanagari\', sans-serif; line-height: 1.6">“यो परामर्श रेकर्ड गर्दा हुन्छ? यसबाट डाक्टरको नोट तयार हुन्छ।”</span>'),
            kv2('On every note', '“AI drafted, reviewed by Dr. Ritu Joshi”'),
            kv2('In messages', 'Patients are told they are writing to the clinic’s assistant when an agent replies.')]
    data = [kv2('Consultation recordings', 'Deleted 30 days after the note is signed'),
            kv2('Notes and images', 'Kept with the patient’s record, as before'),
            kv2('Who can change this', 'Dr. Anil Sharma (owner)')]
    e = btn('Edit wording', 'neutral', 32) if role == OW else ''
    return side_card('What patients are told', rows, f'<div>{e}</div>' if e else '') + side_card('Data', data)


def ai(role, state='normal', cover=None):
    on = state != 'off'
    master, uses = ai_main(role, on, state)
    right = vonly() if role == RO else (chip('Owner only', 'gray') if role == MG else '')
    top = ''
    if state == 'down':
        top = banner('Agents are paused.', 'OpenAI is not responding. Confirmations on fixed templates still send. Recordings are kept and turned into notes when it is back.', 'Status')
    if state == 'off':
        body = centre('agents', 'gray', 'AI is off for Bright Smile',
                      'Nothing is sent to an AI provider. Before you turn it on, you see exactly what is sent where, and you set a monthly budget.',
                      btn('Review and turn on AI') if role == OW else small('Dr. Anil Sharma can turn it on.'))
        left = master + box('', body, pad='8px 20px') + providers_table()
    else:
        left = master + uses + providers_table(state)
    content = head('AI and privacy', AI_SUB, right) + two_col(left, ai_side(role))
    inner = settings_title() + shell('AI and privacy', role, content)
    st = {'normal': 'Normal', 'off': 'Empty (AI off)', 'down': 'Agents paused (AI not responding)'}[state]
    if role == RO:
        st = 'Normal (view only)'
    if role == MG:
        st = 'Normal (owner controls)'
    if cover:
        return b('Settings AI and privacy', role, cover[0], inner, cover=cover[1])
    return b('Settings AI and privacy', role, st, inner, top, badge_n=(16 if state == 'down' else None))


def ai_loading():
    content = head('AI and privacy', AI_SUB) + two_col(skel_box(70, '30%') + skel_box(150, '25%') + skel_box(120, '25%'), skel_box(220, '50%') + skel_box(120, '30%'))
    return b('Settings AI and privacy', OW, 'Loading', settings_title() + shell('AI and privacy', OW, content))


def ai_error():
    master, uses = ai_main(OW)
    content = head('AI and privacy', AI_SUB) + two_col(master + error_box('The list of AI uses did not load', 'The AI switch above is up to date. Nothing has changed.') + providers_table(), ai_side(OW))
    return b('Settings AI and privacy', OW, 'Error', settings_title() + shell('AI and privacy', OW, content))


def ai_off_dialog():
    body = (p2('This stops the agents and the Scribe straight away, at every branch.')
            + '<div style="display: flex; flex-direction: column; gap: 6px">'
            + kv2('Stops', 'Follow-up drafts and replies, and new notes from recordings. Consultations can still be recorded; notes are written by hand.')
            + kv2('Keeps working', 'Confirmations and reminders on fixed templates, the Inbox, the calendar and every other screen.')
            + '</div>')
    return ai(OW, cover=('Turn off dialog', dialog('Turn off AI for Bright Smile?', body, btn('Cancel', 'plain') + btn('Turn off AI'))))


def ai_on_dialog():
    chk = ('<label style="display: flex; gap: 10px; align-items: flex-start"><span style="flex: 0 0 18px; height: 18px; margin-top: 1px; border-radius: 5px; background: #1b1b1b; color: #ffffff; display: flex; align-items: center; justify-content: center">'
           + svg('check', 12, 2.6) + '</span><span>I have read what is sent to OpenAI, and the clinic will ask patients before recording.</span></label>')
    body = ('<div style="display: flex; flex-direction: column; gap: 6px">'
            + kv2('Sent to', 'OpenAI (United States): recordings, transcripts, images and message drafts. Kept up to 30 days, not used for training.')
            + kv2('Turns on', 'The Scribe and the Follow-up agent. The agent starts at level 1: it drafts and a person approves.')
            + '</div>'
            + field('Monthly AI budget', inputbox('NPR 4,000'), 'Agents pause when it is used up. The Scribe keeps working. You can change it any time in Agents › Usage and budget.')
            + chk)
    return ai(OW, 'off', cover=('Turn on dialog', dialog('Turn on AI for Bright Smile', body, btn('Cancel', 'plain') + btn('Turn on AI'), width=560)))


BOARDS = [
    ('SettingsChannelsManagerNormal', '', lambda: channels(MG)),
    ('SettingsChannelsOwnerEmpty', '', channels_empty),
    ('SettingsChannelsManagerLoading', '', channels_loading),
    ('SettingsChannelsManagerError', '', lambda: channels(MG, 'smsdown')),
    ('SettingsChannelsManagerPauseDialog', '', lambda: channels(MG, cover=pause_dialog())),
    ('SettingsChannelsManagerPaused', '', lambda: channels(MG, 'paused')),
    ('SettingsChannelsManagerAskDialog', '', lambda: channels(MG, cover=ask_dialog())),
    ('SettingsChannelsReadOnlyNormal', '', lambda: channels(RO)),
    ('SettingsChannelsFrontDeskNoAccess', '', frontdesk_noaccess),
    ('SettingsTemplatesManagerList', '', lambda: templates(MG)),
    ('SettingsTemplatesManagerLoading', '', lambda: templates(MG, state='loading')),
    ('SettingsTemplatesManagerEditEnglish', '', lambda: tpl_edit('English')),
    ('SettingsTemplatesManagerEditNepali', '', lambda: tpl_edit('नेपाली')),
    ('SettingsRulesManagerNormal', '', lambda: rules(MG)),
    ('SettingsRulesManagerSaved', '', lambda: rules(MG, 'saved')),
    ('SettingsConsentManagerNormal', '', lambda: consent(MG)),
    ('SettingsConsentManagerOffDialog', '', consent_off_dialog),
    ('SettingsConsentManagerOff', '', lambda: consent(MG, off=True)),
    ('SettingsAIOwnerNormal', '', lambda: ai(OW)),
    ('SettingsAIOwnerEmpty', '', lambda: ai(OW, 'off')),
    ('SettingsAIOwnerLoading', '', ai_loading),
    ('SettingsAIOwnerError', '', ai_error),
    ('SettingsAIOwnerPaused', '', lambda: ai(OW, 'down')),
    ('SettingsAIOwnerOffDialog', '', ai_off_dialog),
    ('SettingsAIOwnerOnDialog', '', ai_on_dialog),
    ('SettingsAIManagerNormal', '', lambda: ai(MG)),
    ('SettingsAIReadOnlyNormal', '', lambda: ai(RO)),
]

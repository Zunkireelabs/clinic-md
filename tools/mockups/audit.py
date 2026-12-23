# Settings › Audit log (Phase 2). Reads action_log (012) and everything that writes to it (013 hub, 014-016).
# Who sees it: owner (admin) all branches; manager their branches; read-only (admin_viewer) all, view only; front desk and practitioner: no.
from settings import *
from settings import b as sb

AU_SUB = 'Every change in the clinic, by a person or an agent. Entries cannot be edited or deleted.'

# time, who(kind, name, approved), what, target, branch, result(text, tone), detail-key
ROWS = [
    ('Today', [
        ('9:42 am', ('agent', 'Follow-up agent', 'Approved by Anita Karki'), 'Sent a booking confirmation · SMS', 'Sita Gurung · BK-20261124-0012', 'Lalitpur', ('Done', 'green'), 'send'),
        ('9:31 am', ('person', 'Anita Karki', ''), 'Took over the conversation', 'Maya Shrestha', 'Lalitpur', ('Done', 'green'), ''),
        ('9:20 am', ('agent', 'Follow-up agent', ''), 'Tried to send a reminder · SMS', 'Hari Thapa · BK-20261124-0031', 'Lalitpur', ('Refused: patient replied STOP', 'red'), ''),
        ('9:05 am', ('person', 'Suresh Bhandari', ''), 'Moved a visit to 25 Nov, 11:00 am', 'Rajan Shakya · BK-20261124-0007', 'Lalitpur', ('Undone by Suresh Bhandari', 'gray'), ''),
        ('8:58 am', ('person', 'Suresh Bhandari', ''), 'Raised “Day-before reminder” to level 2', 'Follow-up agent playbook', 'All branches', ('Done', 'green'), ''),
        ('8:40 am', ('patient', 'Patient', ''), 'Replied STOP · SMS', 'Hari Thapa', 'Lalitpur', ('Done', 'green'), ''),
        ('8:14 am', ('agent', 'Follow-up agent', ''), 'Handed a conversation to front desk as urgent', 'Maya Shrestha', 'Lalitpur', ('Done', 'green'), ''),
        ('8:02 am', ('rule', 'Rule: YES confirms', ''), 'Marked a visit confirmed', 'Nisha Pradhan · BK-20261124-0004', 'Baneshwor', ('Done', 'green'), ''),
    ]),
    ('Yesterday', [
        ('6:10 pm', ('person', 'Dr. Anil Sharma', ''), 'Set the monthly AI budget to NPR 4,000', 'AI and privacy', 'All branches', ('Done', 'green'), ''),
        ('5:48 pm', ('person', 'Kamala Shrestha', ''), 'Recorded marketing agreement from a paper form', 'Bishnu Rai', 'Baneshwor', ('Done', 'green'), ''),
        ('2:15 pm', ('person', 'Suresh Bhandari', ''), 'Paused SMS: “wrong clinic name in the sender”', 'Channels', 'All branches', ('Done', 'green'), ''),
    ]),
]


def who_cell(w):
    kind, name, appr = w
    if kind == 'agent':
        c = chip(name, 'agent')
    elif kind == 'rule':
        c = chip(name, 'gray')
    elif kind == 'patient':
        c = f'<span style="color: var(--text2)">{name}</span>'
    else:
        c = f'<span style="font-weight: 500">{name}</span>'
    a = f'<div style="margin-top: 4px">{chip(appr, "gray")}</div>' if appr else ''
    return f'{c}{a}'


def au_table(rows, branch_col=True, sel=None):
    cols = ['Time', 'Who', 'What happened'] + (['Branch'] if branch_col else []) + ['Result']
    h = ''.join(f'<th scope="col" style="text-align: left; padding: 8px 12px; font-size: 12px; font-weight: 600; color: var(--text2); white-space: nowrap">{c}</th>' for c in cols)
    body = ''
    for day, items in rows:
        body += f'<tr><th scope="rowgroup" colspan="{len(cols)}" style="text-align: left; padding: 14px 12px 6px; font-size: 12px; font-weight: 600; color: var(--text2)">{day}</th></tr>'
        for t, w, what, about, br, res, key in items:
            on = key == sel and sel
            body += (f'<tr style="border-top: 1px solid var(--line); vertical-align: top; background: {"var(--neutral)" if on else "transparent"}">'
                     f'<td style="padding: 12px; width: 72px; white-space: nowrap; font-variant-numeric: tabular-nums; color: var(--text2)">{t}</td>'
                     f'<td style="padding: 12px; width: 210px">{who_cell(w)}</td>'
                     f'<td style="padding: 12px"><a href="#" style="text-decoration: none; font-weight: 500">{what}</a><div style="color: var(--text2); font-size: 12px; margin-top: 2px">{about}</div></td>'
                     + (f'<td style="padding: 12px; color: var(--text2); white-space: nowrap">{br}</td>' if branch_col else '')
                     + f'<td style="padding: 12px; width: 220px">{chip(res[0], res[1])}</td></tr>')
    return f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{h}</tr></thead><tbody>{body}</tbody></table>'


def dd(label):
    return (f'<button type="button" style="flex: 0 0 auto; display: inline-flex; align-items: center; gap: 6px; height: 32px; padding: 0 10px; border-radius: 10px; '
            f'border: 1px solid rgba(0,0,0,0.16); background: var(--card); font-size: 12px; font-weight: 500; white-space: nowrap">{label}{svg("down", 14, 2)}</button>')


def search(ph, value=''):
    v = f'<span style="color: var(--text)">{value}</span>' if value else f'<span style="color: #6a6a6a">{ph}</span>'
    return (f'<label style="flex: 0 0 280px; display: flex; align-items: center; gap: 8px; height: 32px; box-sizing: border-box; padding: 0 10px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16); background: var(--card); color: var(--text2); font-size: 12px">'
            f'{svg("search", 14, 1.8)}<span style="position: absolute; width: 1px; height: 1px; overflow: hidden; clip: rect(0 0 0 0)">{ph}</span>{v}</label>')


def filters(role, who='Everyone', value=''):
    br = dd('All branches') if role in (OW, RO) else dd('Lalitpur')
    return (f'<div style="display: flex; align-items: center; gap: 8px; flex-wrap: wrap; padding: 0 12px">{search("Search a patient, booking or person", value)}'
            f'{dd("Who: " + who)}{dd("What: Everything")}{br}{dd("Last 7 days")}</div>')


def au_head(role):
    right = vonly() if role == RO else (btn('Download CSV', 'neutral', 36) if role == OW else '')
    return head('Audit log', AU_SUB, right)


def au_side(role):
    rows = [kv2('What is recorded', 'Every booking change, message, hand-off, consent, setting, AI and agent change: who did it, on whose approval, and the result.'),
            kv2('Refused actions', 'Recorded too, with the reason, so you can see what an agent was stopped from doing.'),
            kv2('Kept for', 'As long as the clinic’s records. Nobody, including Zunkiree, can edit or delete an entry.')]
    if role == MG:
        rows.append(kv2('You see', 'Lalitpur. Dr. Anil Sharma sees every branch.'))
    return side_card('About the audit log', rows)


def au_note(role):
    t = ('Refused actions are recorded too, with the reason, so you can see what an agent was stopped from doing. '
         'Entries are kept as long as the clinic’s records, and nobody, including Zunkiree, can edit or delete one.')
    if role == MG:
        t = 'You see Lalitpur and clinic-wide changes. Dr. Anil Sharma sees every branch. ' + t
    return f'<p style="margin: 0; color: var(--text2); font-size: 12px">{t}</p>'


def audit(role=OW, state='normal', cover=None):
    branch_col = role in (OW, RO)
    rows = ROWS
    if role == MG:
        rows = [(d, [r for r in items if r[4] in ('Lalitpur', 'All branches')]) for d, items in ROWS]
    sel = 'send' if cover else None
    tbl = au_table(rows, branch_col, sel)
    more = '<div style="padding: 12px; text-align: center"><button type="button" style="height: 32px; padding: 0 12px; border-radius: 10px; border: 0; background: var(--neutral); font-weight: 500">Show earlier</button></div>'
    body = box('', filters(role) + tbl + more, pad='16px 8px 8px', gap=8)
    if state == 'loading':
        body = box('', filters(role) + '<div aria-busy="true" style="display: flex; flex-direction: column; gap: 14px; padding: 12px">' + ''.join(sk('100%', 20) for _ in range(9)) + '</div>', pad='16px 8px', gap=8)
    if state == 'error':
        body = box('', filters(role) + centre('alert', 'red', 'The audit log did not load', 'Nothing is lost: every action is still being recorded. Try again in a moment.', btn('Try again', 'neutral')), pad='16px 8px', gap=8)
    if state == 'empty':
        body = box('', filters(role) + centre('template', 'gray', 'Nothing recorded yet', 'When anyone in the clinic, or an agent, changes a booking, sends a message or changes a setting, it shows here.'), pad='16px 8px', gap=8)
    if state == 'noresults':
        body = box('', filters(role, 'Agents', 'Gopal Gurung') + centre('search', 'gray', 'No entries match', 'No agent did anything for Gopal Gurung in the last 7 days.', btn('Clear filters', 'neutral')), pad='16px 8px', gap=8)
    inner = settings_title() + shell('Audit log', role, au_head(role) + body + au_note(role))
    st = {'normal': 'Normal', 'loading': 'Loading', 'error': 'Error', 'empty': 'Empty (new clinic)', 'noresults': 'No results'}[state]
    if role == RO:
        st = 'Normal (view only)'
    if role == MG and state == 'normal':
        st = 'Normal (own branch)'
    if cover:
        return sb('Settings audit log', role, 'Entry detail', inner, cover=cover)
    return sb('Settings audit log', role, st, inner, badge_n=0 if state == 'empty' else None)


def entry_detail():
    def row(k, v):
        return (f'<div style="display: grid; grid-template-columns: 140px minmax(0, 1fr); gap: 16px; padding: 10px 0; border-top: 1px solid var(--line)">'
                f'<div style="color: var(--text2)">{k}</div><div>{v}</div></div>')
    msg = ('<div style="padding: 10px 14px; border-radius: 14px 14px 14px 4px; background: #f1f1f1">Hi Sita Gurung, your Scaling and polishing at Bright Smile Lalitpur is on '
           '24 Nov at 10:30 am. Reply YES to confirm, or call 01-5550123 to change it.</div>')
    inner = (f'<div style="display: flex; align-items: center; gap: 8px; flex-wrap: wrap">{chip("Follow-up agent drafted", "agent")}{chip("Approved by Anita Karki", "gray")}{chip("Done", "green")}</div>'
             + '<div>'
             + row('When', 'Today, 9:42 am (draft made at 9:12 am)')
             + row('What', 'Sent a booking confirmation by SMS')
             + row('About', '<a href="#">Sita Gurung</a> · <a href="#">BK-20261124-0012</a>, Lalitpur')
             + row('Playbook', 'Booking confirmation · level 1 (a person approves)')
             + row('Checked before sending', 'Agreed to service messages (booking, 3 Oct) · outside quiet hours · SMS connected')
             + row('Edited before approval', 'No')
             + row('Delivery', 'Delivered at 9:42 am · Aakash SMS · 1 part · NPR 1.20')
             + '</div>'
             + f'<div style="display: flex; flex-direction: column; gap: 8px"><span style="font-weight: 600">Message sent</span>{msg}</div>'
             + small('Entry 7f3e…a91c. Entries cannot be edited or deleted.'))
    foot = '<span style="flex: 1 1 auto"></span>' + btn('Open conversation', 'neutral') + btn('Close', 'plain')
    return audit(OW, cover=sheet('Sent a booking confirmation', inner, foot))


def practitioner_noaccess():
    body = centre('lock', 'gray', 'The audit log is for owners and managers',
                  'You can see what happened on your own patients’ visits on each patient’s timeline.', btn('Go to Home') + btn('Open Patients', 'neutral'))
    inner = f'<div style="flex: 1 1 auto; display: flex; align-items: center; justify-content: center">{box("", body, pad="24px 32px")}</div>'
    return board('Settings audit log · Practitioner · No permission · P2 · new', PR, 3, page(inner), active='', h=1000)


BOARDS = [
    ('SettingsAuditOwnerNormal', '', lambda: audit(OW)),
    ('SettingsAuditOwnerEmpty', '', lambda: audit(OW, 'empty')),
    ('SettingsAuditOwnerLoading', '', lambda: audit(OW, 'loading')),
    ('SettingsAuditOwnerError', '', lambda: audit(OW, 'error')),
    ('SettingsAuditOwnerNoResults', '', lambda: audit(OW, 'noresults')),
    ('SettingsAuditOwnerDetail', '', entry_detail),
    ('SettingsAuditManagerNormal', '', lambda: audit(MG)),
    ('SettingsAuditReadOnlyNormal', '', lambda: audit(RO)),
    ('SettingsAuditPractitionerNoAccess', '', practitioner_noaccess),
]

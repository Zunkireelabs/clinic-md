# Platform (30): Zunkiree's own screens, plus the clinic owner's side of plans, top-ups and pack updates.
# Decided (Sadin, 2026-11-25): Zunkiree staff set up each clinic (create, pick pack, connect channels, invite the owner); self-serve sign-up
# waits for Phase 7. Plans: a monthly fee per branch that includes an AI, message and call allowance, with top-ups (prices: CMD-61, shown as
# [PRICE]). The plan sets the allowance; the owner is told at 80% and 100% and can buy a top-up; Zunkiree can raise a limit by hand.
# Agent quality: a weekly random sample of live conversations, patient names and phones masked, every open logged, the clinic sees a
# review happened. Pack updates: Zunkiree's parts (AI prompts, image types) roll out after the test set passes; clinic-editable parts
# (labels, forms, note template) are offered and never overwrite a clinic's edits.
# Lead's reading where nothing was decided: one Zunkiree staff role (no platform roles drawn); allowance figures follow the approved Agents
# boards (NPR 2,000 AI per branch); calls show "Not on yet" (no phone agent live); what happens to an overdue invoice is not drawn.
# "Now" is Wed 25 Nov 2026. Smile Care Pokhara, Dentique Bhaktapur, Lumen Skin Clinic and the Zunkiree staff names are made up.
import re
from kit import *
from agents import (page, box, two_col, error_box, skel_box, skel_rows, side_card, kv2, meter, tile, badge, dialog, field, inputbox, radio, switch, centre, skel_tiles)
from settings import head, subtabs, shell, settings_title
from settings2 import sb, rows_table, kvrow, pk, FORMS
from patients import th, td, toast, sheet, checkbox
from agents import OW
import phone
from phone import pboard, pbtn, section, OWN

ICON.update({'plus': 'M12 5v14M5 12h14', 'chev': 'M9 6l6 6-6 6', 'building': 'M4 21V5l8-3 8 3v16M9 21v-4h6v4M8 8h.01M12 8h.01M16 8h.01M8 12h.01M12 12h.01M16 12h.01',
             'box': 'M3 7l9-4 9 4-9 4zM3 7v10l9 4 9-4V7M12 11v10', 'gauge': 'M4 18a8 8 0 1 1 16 0M12 18l4-6', 'card': 'M3 6h18v12H3zM3 10h18M7 15h4',
             'flag': 'M5 21V4h11l-2 4 2 4H5', 'qr': 'M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h2v2h-2zM18 14h2v2h-2zM14 18h2v2h-2zM18 18h2v2h-2z'})

NOW = 'Wed 25 Nov 2026'
PNAV = [('Clinics', 'building'), ('Requests', 'inbox'), ('Packs', 'box'), ('Agent quality', 'spark'), ('Usage', 'gauge'), ('Plans and billing', 'card')]


def psidebar(active):
    items = []
    for item, ic in PNAV:
        on = item == active
        b = ('<span style="display: inline-flex; align-items: center; height: 20px; padding: 0 8px; border-radius: 9999px; font-size: 12px; font-weight: 500; background: var(--accent); color: #ffffff">3</span>'
             if item == 'Requests' else '')
        items.append(f'<a href="#"{" aria-current=\"page\"" if on else ""} style="display: flex; align-items: center; gap: 10px; height: 36px; box-sizing: border-box; padding: 0 10px; border-radius: 10px; '
                     f'text-decoration: none; font-weight: 500; background: {"var(--neutral)" if on else "transparent"}; color: {"var(--text)" if on else "var(--text2)"}">{svg(ic)}<span style="flex: 1 1 auto">{item}</span>{b}</a>')
    return (f'<aside style="flex: 0 0 232px; box-sizing: border-box; padding: 16px 12px; display: flex; flex-direction: column; gap: 16px; border-right: 1px solid var(--line)">'
            f'<div style="display: flex; align-items: center; gap: 10px; padding: 6px 8px"><span style="flex: 0 0 32px; height: 32px; border-radius: 10px; background: var(--accent); color: #ffffff; display: flex; align-items: center; justify-content: center; font-weight: 700; font-size: 12px">Z</span>'
            f'<span><span style="display: block; font-weight: 600">ClinicMD Platform</span><span style="display: block; color: var(--text2); font-size: 12px">Zunkiree staff only</span></span></div>'
            f'<nav aria-label="Platform" style="display: flex; flex-direction: column; gap: 2px">{"".join(items)}</nav>'
            f'<div style="margin-top: auto; display: flex; flex-direction: column; gap: 8px"><a href="#" style="display: flex; align-items: center; gap: 10px; height: 36px; padding: 0 10px; border-radius: 10px; text-decoration: none; font-weight: 500; color: var(--text2)">{svg("money")}<span>Revenue share</span></a>'
            f'<div style="display: flex; align-items: center; gap: 10px; padding: 8px 10px; border-top: 1px solid var(--line)"><span style="flex: 0 0 28px; height: 28px; border-radius: 9999px; background: #e2e2e2; display: flex; align-items: center; justify-content: center; font-weight: 600; font-size: 12px">NR</span>'
            f'<span><span style="display: block; font-weight: 500">Nisha Rai</span><span style="display: block; color: var(--text2); font-size: 12px">Zunkiree</span></span></div></div></aside>')


def pb(title, active, inner, cover='', top=''):
    html = board(f'Platform · {title} · Desktop', 'owner', 0, page(inner, top), cover=cover, active='Home')
    return re.sub(r'<aside style="flex: 0 0 232px.*?</aside>', lambda m: psidebar(active), html, count=1, flags=re.S)


def phead(title, sub, right='', tabs=''):
    return head(title, sub, right, tabs)


def money(n):
    return f'<span style="font-variant-numeric: tabular-nums">NPR {n}</span>'


def pct_cell(p, warn=None):
    col = '#1b1b1b' if p < 80 else '#8a5a00'
    tag = f' {chip("Over 80%", "yellow")}' if p >= 80 and p < 100 else (f' {chip("Used up", "red")}' if p >= 100 else '')
    return (f'<div style="display: flex; align-items: center; gap: 8px; min-width: 160px"><div role="progressbar" aria-valuenow="{p}" aria-valuemin="0" aria-valuemax="100" aria-label="Allowance used" style="flex: 0 0 72px; height: 6px; border-radius: 9999px; background: #e2e2e2; overflow: hidden">'
            f'<div style="width: {min(p, 100)}%; height: 100%; background: {col}"></div></div><span style="font-variant-numeric: tabular-nums">{p}%</span>{tag}</div>')


def link(t):
    return f'<a href="#" style="font-weight: 600; text-decoration: none">{t}</a>'


def search_box(ph, value=''):
    v = f'value="{value}"' if value else ''
    return (f'<label style="flex: 0 0 340px; display: flex; align-items: center; gap: 8px; height: 36px; box-sizing: border-box; padding: 0 12px; border-radius: 10px; border: 1px solid var(--line); background: var(--card); color: var(--text2)">'
            f'{svg("search", 16, 1.8)}<span style="position: absolute; width: 1px; height: 1px; overflow: hidden; clip: rect(0 0 0 0)">{ph}</span>'
            f'<input type="text" placeholder="{ph}" {v} style="flex: 1 1 auto; min-width: 0; border: 0; outline: 0; background: transparent; font: inherit; color: var(--text)"></label>')


def seg(opts, on):
    return ('<div role="radiogroup" aria-label="Filter" style="display: inline-flex; gap: 2px; padding: 2px; border-radius: 10px; background: var(--neutral)">'
            + ''.join(f'<button type="button" role="radio" aria-checked="{"true" if o == on else "false"}" style="height: 30px; padding: 0 12px; border-radius: 8px; border: 0; font-weight: 500; '
                      f'background: {"var(--card)" if o == on else "transparent"}; box-shadow: {"0 1px 2px rgba(0,0,0,0.12)" if o == on else "none"}; color: var(--text)">{o}</button>' for o in opts) + '</div>')


def note(t):
    return f'<div style="color: var(--text2); font-size: 12px">{t}</div>'


def steps(items):
    out = []
    for done, t, sub, act in items:
        mark = (f'<span style="flex: 0 0 24px; height: 24px; border-radius: 9999px; background: #bce0bb; color: #00490b; display: flex; align-items: center; justify-content: center">{svg("check", 14, 2.4)}</span>'
                if done == 'done' else
                f'<span style="flex: 0 0 24px; height: 24px; border-radius: 9999px; background: #fae19e; color: #4b3900; display: flex; align-items: center; justify-content: center">{svg("pause", 12, 2.4)}</span>'
                if done == 'wait' else
                '<span style="flex: 0 0 24px; height: 24px; box-sizing: border-box; border-radius: 9999px; border: 2px solid #6a6a6a"></span>')
        out.append(f'<div style="display: flex; gap: 12px; align-items: center; padding: 12px 0; border-top: 1px solid var(--line)">{mark}<div style="flex: 1 1 auto; min-width: 0">'
                   f'<div style="font-weight: 600">{t}</div><div style="color: var(--text2)">{sub}</div></div>{act}</div>')
    return ''.join(out)


# ================================================================ Clinics

CLINICS = [
    ('Bright Smile Dental Clinic', 'bright-smile-dental', 'Dental 1.4', 2, 'Live', 38, 'SMS, WhatsApp, Viber', 'Asked for Messenger'),
    ('Smile Care Pokhara', 'smile-care-pokhara', 'Dental 1.4', 1, 'Live', 84, 'SMS, WhatsApp', 'Over 80%'),
    ('Dentique Bhaktapur', 'dentique', 'Dental 1.3', 1, 'Live', 12, 'SMS', 'Invoice overdue'),
    ('Nexa Healthcare', 'nexa-healthcare', 'General 1.0', 1, 'Setting up', None, 'SMS pending', '4 of 7 steps'),
    ('Lumen Skin Clinic', 'lumen-skin', 'Dermatology 0.3', 1, 'Setting up', None, '—', 'Pack is a draft'),
]


def clinic_rows(rows=CLINICS):
    out = []
    for n, slug, pack, br, st, p, ch, flag in rows:
        stc = chip(st, 'green') if st == 'Live' else chip(st, 'yellow')
        use = pct_cell(p) if p is not None else '<span style="color: var(--text2)">Starts at go-live</span>'
        out.append((f'<div>{link(n)}<div style="color: var(--text2); font-size: 12px">app.clinicmd.pro/{slug}</div></div>', pack, str(br), stc, use,
                    f'<span style="color: var(--text2)">{ch}</span>', f'<span style="color: var(--text2)">{flag}</span>'))
    return rows_table(['Clinic', 'Pack', 'Branches', 'Status', 'AI allowance (Nov)', 'Channels', 'Needs a look'], out)


def clinics_top(state=''):
    return (phead('Clinics', '5 clinics · 3 live, 2 setting up', btn('Set up a clinic', 'primary', 36, 'plus'))
            + f'<div style="display: flex; align-items: center; gap: 12px">{search_box("Search clinic name or web address", "pokhra" if state == "none" else "")}{seg(["All", "Live", "Setting up", "Needs a look"], "All")}</div>')


def clinics(cover=''):
    tiles = ('<div style="display: flex; gap: 12px">' + tile('Live clinics', '3', '+1 in Nov', 'green', '4 branches in all') + tile('Setting up', '2', 'Nexa, Lumen', 'gray', 'Oldest started Mon 16 Nov')
             + tile('Over 80% of allowance', '1', 'Smile Care', 'gray', 'Owner told on Mon 23 Nov') + tile('Open requests', '3', '2 due today', 'gray', 'Reply within one working day') + '</div>')
    return pb('Clinics · Normal', 'Clinics', clinics_top() + tiles + box('', clinic_rows(), pad='8px 20px'), cover)


def clinics_loading():
    return pb('Clinics · Loading', 'Clinics', clinics_top() + skel_tiles() + skel_rows(5))


def clinics_error():
    return pb('Clinics · Error', 'Clinics', clinics_top() + error_box('Clinics didn’t load', 'The connection to the database dropped. Nothing was changed.'))


def clinics_none():
    body = box('', centre('search', 'gray', 'No clinic matches “pokhra”', 'Check the spelling, or search the web address. Smile Care Pokhara is at smile-care-pokhara.', btn('Clear search', 'neutral')), pad='8px 20px')
    return pb('Clinics · No results', 'Clinics', clinics_top('none') + body)


def new_clinic():
    body = (field('Clinic name', inputbox('Sunrise Dental Dharan'))
            + field('Web address', inputbox('app.clinicmd.pro/<strong>sunrise-dental</strong>'), 'Patients book here. It can’t change after go-live.')
            + field('Specialty pack', inputbox('Dental 1.4'))
            + field('Plan', inputbox('Clinic · per branch, NPR [PRICE] a month, AI, SMS and call allowance included'))
            + field('Branches', inputbox('1 · Main Road, Dharan'), 'More branches can be added later. Each adds to the monthly fee and the allowance.')
            + field('Owner', inputbox('Dr. Rojina Limbu · 98420 31876 · rojina@sunrisedental.com.np'), 'They get the invite once the clinic is ready, not now.'))
    foot = btn('Create the clinic') + btn('Cancel', 'plain') + '<span style="margin-left: auto">' + note('Saved to the platform log with your name.') + '</span>'
    return clinics(sheet('Set up a clinic', 'Step 1 of 7. The rest is a checklist on the clinic’s page.', body, foot)).replace('Clinics · Normal', 'Clinics · Set up a clinic (sheet)')


def clinic_head(name, st, sub, right=''):
    return (f'<header style="display: flex; flex-direction: column; gap: 8px"><nav aria-label="Breadcrumb" style="font-size: 12px; color: var(--text2)"><a href="#" style="color: var(--text2)">Clinics</a> / {name}</nav>'
            f'<div style="display: flex; align-items: center; gap: 12px"><div style="flex: 1 1 auto; min-width: 0"><h1 style="margin: 0; font-size: 24px; font-weight: 600; line-height: 1.25">{name} {st}</h1>'
            f'<div style="color: var(--text2)">{sub}</div></div><div style="display: flex; gap: 8px">{right}</div></div></header>')


SETUP = [('done', 'Clinic, web address and plan', 'Nexa Healthcare · app.clinicmd.pro/nexa-healthcare · Clinic plan, 1 branch', btn('Edit', 'neutral', 32)),
         ('done', 'Pack: General 1.0', 'Labels Doctor, Room, Test · 3 intake forms · note template', btn('Change', 'neutral', 32)),
         ('done', 'Branch, hours and rooms', 'Putalisadak · Sun–Fri 7:00 am – 6:00 pm · 3 rooms', btn('Edit', 'neutral', 32)),
         ('done', 'Price list', '42 tests imported from their Excel file', btn('Open', 'neutral', 32)),
         ('wait', 'Channels', 'SMS: sender ID “NEXAHEALTH” sent to Aakash SMS on Fri 20 Nov, usually 3–5 working days · WhatsApp: business account application not started', btn('Connect a channel', 'neutral', 32)),
         ('todo', 'Agents', 'Follow-up agent: confirmations and reminders at level 2. Needs a channel first.', btn('Set up', 'neutral', 32, disabled=True)),
         ('todo', 'Invite the owner', 'Dr. Bikash Adhikari · 98510 77310. Sent when the steps above are done.', btn('Send invite', 'neutral', 32, disabled=True))]


def clinic_setup(cover=''):
    side = side_card('Before go-live', [kv2('Needed', 'Every step done, and a test booking made end to end'), kv2('Phone agent', 'Promised to Nexa; not part of setup until it is live'),
                                       kv2('Started', 'Mon 16 Nov by Nisha Rai')], btn('Go live', 'primary', 36, disabled=True))
    inner = clinic_head('Nexa Healthcare', chip('Setting up', 'yellow'), '4 of 7 steps done · General 1.0 · Clinic plan, 1 branch') + two_col(box('Setup', steps(SETUP), pad='16px 20px', gap=0), side)
    return pb('Clinic · Setting up (checklist)', 'Clinics', inner, cover)


def connect_channel():
    body = (f'<div style="display: flex; flex-direction: column; gap: 10px">{radio(True, "SMS", "Aakash SMS · sender ID, about NPR 1.20 a message")}{radio(False, "WhatsApp", "Business account through Meta; needs the clinic’s registration papers")}'
            f'{radio(False, "Viber", "Business sender; usually 2 weeks")}</div>'
            + field('Sender ID', inputbox('NEXAHEALTH'), 'Up to 11 letters. Aakash approves it.')
            + field('Status', inputbox('Sent to Aakash SMS · Fri 20 Nov'))
            + note('Zunkiree holds the provider account. The clinic sees the status, the sender and the cost, never a key.'))
    return clinic_setup(dialog('Connect a channel for Nexa Healthcare', body, btn('Cancel', 'plain') + btn('Save'), 560)).replace('Setting up (checklist)', 'Setting up · Connect a channel (dialog)')


def clinic_live():
    tiles = ('<div style="display: flex; gap: 12px">' + tile('AI allowance used', '38%', 'NPR 1,520', 'gray', 'of NPR 4,000 · resets 1 Dec') + tile('Messages this month', '1,240', '420 SMS', 'gray', 'SMS allowance 2,000')
             + tile('Visits handled by agents', '61%', '+4 pts', 'green', 'confirmed before the visit') + tile('Open requests', '2', '2 due today', 'gray', 'Messenger, pack question') + '</div>')
    ch = rows_table(['Channel', 'Sender', 'Status', 'Cost this month'], [('SMS', 'BRIGHTSMILE', chip('Working', 'green'), money('504')), ('WhatsApp', '+977 980-1234567', chip('Working', 'green'), money('0')),
                                                                       ('Viber', 'Bright Smile Dental', chip('Working', 'green'), money('0')), ('Messenger', '—', chip('Asked for · Tue 24 Nov', 'yellow'), '—')])
    ag = rows_table(['Agent', 'Level', 'At', 'This week'], [(chip('Follow-up agent', 'agent'), 'Up to 2', 'Both branches', '312 actions · 9 hand-offs'), (chip('Scribe', 'agent'), '1 (signs)', 'Lalitpur', '48 notes · 44 signed same day'),
                                                         (chip('Owner’s advisor', 'agent'), '1', 'Owner', '5 briefings')])
    log = ''.join(f'<div style="display: flex; gap: 12px; padding: 8px 0; border-top: 1px solid var(--line)"><span style="flex: 0 0 96px; color: var(--text2); font-size: 12px">{t}</span><span>{w}</span></div>' for t, w in
                  [('Tue 24 Nov', 'Kiran Thapa reviewed 3 conversations (names hidden)'), ('Mon 16 Nov', 'Dental pack 1.4 note prompt rolled out after 48 of 48 tests passed'), ('Thu 12 Nov', 'Nisha Rai connected Viber')])
    side = (side_card('Plan', [kv2('Plan', 'Clinic · 2 branches · NPR [PRICE] a month'), kv2('Allowance', 'AI NPR 4,000 · SMS 2,000 · calls 400 min'), kv2('Owner', 'Dr. Anil Sharma · 98510 11223'), kv2('Live since', 'Sun 13 Sep 2026')],
                      f'<div style="display: flex; gap: 8px">{btn("Raise a limit", "neutral", 32)}{btn("Pause agents", "plain", 32)}</div>')
            + side_card('Zunkiree actions here', [log], note('The clinic sees these in its audit log.')))
    inner = (clinic_head('Bright Smile Dental Clinic', chip('Live', 'green'), 'Dental 1.4 · 2 branches · Lalitpur and Baneshwor', btn('Open pack settings', 'neutral'))
             + tiles + two_col(box('Channels', ch, pad='16px 20px') + box('Agents', ag, pad='16px 20px'), side))
    return pb('Clinic · Live', 'Clinics', inner)


# ================================================================ Requests

REQ = [('Bright Smile Dental Clinic', 'New channel: Messenger', 'Dr. Anil Sharma · Tue 24 Nov, 4:10 pm', 'Due today', 'red'),
       ('Bright Smile Dental Clinic', 'Pack question: “The note has no tooth mobility grade”', 'Dr. Ritu Joshi via Ask Zunkiree · Tue 24 Nov, 11:02 am', 'Due today', 'red'),
       ('Dentique Bhaktapur', 'PAN bill mode from 1 Paush 2083 (Wed 16 Dec)', 'Ramesh Karmacharya · Wed 25 Nov, 7:55 am', 'Due Thu 26 Nov', 'gray'),
       ('Smile Care Pokhara', 'Top-up paid: AI NPR 1,000', 'Dr. Sabina Gurung · Mon 23 Nov · Fonepay', 'Done automatically', 'green')]


def requests():
    rows = [(f'<div style="font-weight: 600">{w}</div><div style="color: var(--text2); font-size: 12px">{c}</div>', f'<span style="color: var(--text2)">{who}</span>', chip(d, k),
             btn('Open', 'neutral', 32) if k != 'green' else '') for c, w, who, d, k in REQ]
    side = side_card('How requests work', [kv2('Promise to clinics', 'A reply within one working day (Sun–Fri)'), kv2('Where they come from', 'Ask for a channel, Ask Zunkiree, PAN bill mode, top-ups'),
                                           kv2('Replies', 'Go to the person who asked, in the app and by email')])
    inner = phead('Requests', '3 open · 1 done automatically', '', subtabs(['Open', 'Done'], 'Open')) + two_col(box('', rows_table(['Request', 'Asked by', 'Reply by', ''], rows, right=(3,)), pad='8px 20px'), side)
    return pb('Requests · Normal', 'Requests', inner)


# ================================================================ Packs

PACKS = [('Dental', '1.4', 'Live', '3', 'Mon 16 Nov', '48 of 48', '1.5 draft: tooth mobility grade, extraction consent wording'),
         ('General', '1.0', 'Live', '1 setting up', 'Fri 6 Nov', '36 of 36', ''), ('Dermatology', '0.3', 'Draft', '1 waiting', 'Tue 24 Nov', '18 of 30', 'Needs 30 of 30 to reach 1.0')]


def packs():
    rows = [(link(n), v, chip(s, 'green' if s == 'Live' else 'yellow'), c, f'<span style="color: var(--text2)">{d}</span>', t, f'<span style="color: var(--text2)">{x}</span>') for n, v, s, c, d, t, x in PACKS]
    side = side_card('Who owns what', [kv2('Zunkiree’s parts', 'AI prompts and image types. Roll out to every clinic on the pack once the test set passes.'),
                                       kv2('Clinic’s parts', 'Labels, forms and the note template. Offered as an update; a clinic’s own edits are never overwritten.')])
    return pb('Packs · Normal', 'Packs', phead('Packs', 'Starter content for each specialty', btn('New pack', 'neutral', 36, 'plus'))
              + two_col(box('', rows_table(['Pack', 'Version', 'Status', 'Clinics', 'Last release', 'Test set', 'Next'], rows), pad='8px 20px'), side))


PK_TABS = ['Changes in 1.5', 'Labels', 'Forms', 'Note template', 'AI prompts', 'Image types', 'Playbooks', 'Clinic brain']


def pack_head(tab, right=''):
    return (f'<nav aria-label="Breadcrumb" style="font-size: 12px; color: var(--text2)"><a href="#" style="color: var(--text2)">Packs</a> / Dental</nav>'
            + phead('Dental pack', 'Live 1.4 on 3 clinics · draft 1.5', right or btn('Release 1.5', 'primary'), subtabs(PK_TABS, tab)))


CHANGES = [('Zunkiree', 'AI prompt · Consultation note', 'Adds a tooth mobility grade (0–3) to Findings', 'All 3 clinics, after the test set passes'),
           ('Zunkiree', 'Image type', 'Adds “CBCT slice”', 'All 3 clinics'),
           ('Clinic', 'Consent form · Tooth extraction', 'Clearer wording on numbness and bleeding; Nepali checked', 'Offered. Smile Care Pokhara edited this form: their version stays unless they choose the new one.'),
           ('Clinic', 'Label', 'None', '')]


def pack_changes(cover=''):
    rows = [(chip(o, 'agent' if o == 'Zunkiree' else 'gray'), f'<span style="font-weight: 600">{w}</span>', c, f'<span style="color: var(--text2)">{r}</span>') for o, w, c, r in CHANGES[:3]]
    side = side_card('Test set for 1.5', [kv2('Last run', 'Wed 25 Nov, 7:40 am'), kv2('Result', f'48 of 48 passed {chip("Ready", "green")}'), kv2('Cases', '48 real-shaped visits; 6 added from corrected notes this month')],
                     btn('Run again', 'neutral', 32))
    return pb('Pack · Dental · Changes in 1.5', 'Packs', pack_head('Changes in 1.5') + box('What changes', rows_table(['Part', 'What', 'Change', 'Who gets it'], rows), pad='16px 20px') + f'<div style="width: 480px">{side}</div>', cover)


PROMPTS = [('Consultation note', 'OpenAI gpt-4o', 'v12 → v13 (draft)', '48 of 48'), ('Transcript', 'OpenAI whisper-1', 'v4', '20 of 20'), ('Image notes', 'OpenAI gpt-4o', 'v6', '24 of 24'),
           ('Pre-visit summary', 'OpenAI gpt-4o', 'v3', '16 of 16')]


def pack_prompts():
    rows = [(f'<span style="font-weight: 600">{j}</span>', m, v, chip(t, 'green'), btn('Open', 'neutral', 32)) for j, m, v, t in PROMPTS]
    side = side_card('Rules', [kv2('A prompt change ships', 'Only when its whole test set passes'), kv2('Learning', 'Corrected notes join the test set. One clinic’s data never trains another’s agents.'),
                               kv2('Clinics see', 'Settings › Specialty pack › AI and images: the job, the model, “Set by Zunkiree”')])
    return pb('Pack · Dental · AI prompts', 'Packs', pack_head('AI prompts') + two_col(box('', rows_table(['Job', 'Model', 'Version', 'Test set', ''], rows, right=(4,)), pad='8px 20px'), side))


def pack_release():
    body = ('<div style="font-weight: 600">Rolls out now to Bright Smile, Smile Care Pokhara and Dentique Bhaktapur</div>'
            '<ul style="margin: 0; padding-left: 20px"><li>Consultation note prompt v13 (48 of 48 tests passed)</li><li>Image type “CBCT slice”</li></ul>'
            '<div style="font-weight: 600">Offered to the 3 clinics</div><ul style="margin: 0; padding-left: 20px"><li>Tooth extraction consent, new wording. Owners see it in Settings › Specialty pack and choose. Smile Care Pokhara’s own version stays until they choose.</li></ul>'
            + note('Dentique Bhaktapur is still on 1.3: they get 1.5’s prompts now and are offered both form updates.'))
    return pack_changes(dialog('Release Dental 1.5?', body, btn('Cancel', 'plain') + btn('Release 1.5'), 580)).replace('Changes in 1.5 · Desktop', 'Release 1.5 (dialog) · Desktop')


def pack_blocked():
    fails = ''.join(f'<div style="display: flex; gap: 12px; padding: 10px 0; border-top: 1px solid var(--line)"><span>{chip("Failed", "red")}</span><div><div style="font-weight: 600">{c}</div><div style="color: var(--text2)">{w}</div></div></div>' for c, w in
                    [('Case 17 · Child, two primary molars, mobility noted', 'Expected grade 2 on 74 and 75. The draft put both under “Advice given”.'),
                     ('Case 31 · Nepali and English mixed, “dant hallincha”', 'Expected mobility grade 1. The draft left it out.')])
    side = side_card('Test set for 1.5', [kv2('Last run', 'Wed 25 Nov, 7:40 am'), kv2('Result', f'46 of 48 passed {chip("Blocked", "red")}'), kv2('Live clinics', 'Stay on 1.4. Nothing changed for them.')], btn('Run again', 'neutral', 32))
    inner = (pack_head('Changes in 1.5', btn('Release 1.5', 'primary', disabled=True))
             + '<div role="status" style="padding: 12px 16px; border-radius: 10px; background: #ffc4be; color: #76000c"><span style="font-weight: 600">1.5 can’t be released.</span> 2 tests fail. Fix the prompt and run the test set again.</div>'
             + two_col(box('Failed tests', fails, pad='16px 20px', gap=0), side))
    return pb('Pack · Dental · Release blocked (tests fail)', 'Packs', inner)


def owner_pack_update():
    body = ('<div>Zunkiree updated the <strong>Tooth extraction consent</strong> in the Dental pack: clearer wording on numbness and bleeding, Nepali checked.</div>'
            '<div style="display: grid; grid-template-columns: 1fr 1fr; gap: 12px">'
            '<div style="padding: 12px; border-radius: 10px; border: 1px solid var(--line)"><div style="font-weight: 600; margin-bottom: 4px">Yours (edited Tue 3 Nov)</div><div style="color: var(--text2)">“You may feel numb for some hours. Some bleeding is normal.”</div></div>'
            '<div style="padding: 12px; border-radius: 10px; border: 2px solid #1b1b1b"><div style="font-weight: 600; margin-bottom: 4px">New in Dental 1.5</div><div style="color: var(--text2)">“Your lip and tongue may stay numb for 2–4 hours. Don’t eat until it wears off. Light bleeding for a day is normal; call us if it soaks a gauze in an hour.”</div></div></div>'
            + note('Patients who already signed keep the version they signed. Your other forms are not touched.'))
    html = sb('Settings pack', OW, 'Forms · Pack update offered (dialog)', pk(OW, 'Forms', box('', rows_table(['Form', 'Kind', 'When it\'s sent', 'Languages', 'Last changed'], [(f'<span style="font-weight: 600">{n}</span>', chip(k), w, l, e) for n, k, w, l, e in FORMS]), pad='16px 20px')),
              cover=dialog('Update to the extraction consent', body, btn('Keep mine', 'neutral') + btn('Use the new version'), 680))
    html = html.replace('Settings pack · Owner · Forms · Pack update offered (dialog) · P3 · new', 'Platform · Clinic side · Owner · Pack update offered (dialog) · P3 · new')
    return _smile_care(html.replace('Dental pack · version 1.4', 'Dental pack · version 1.5'))


# ================================================================ Agent quality

def quality():
    rows = [(chip('Follow-up agent', 'agent'), '120 of 120', '86%', '2.9%', '30 sampled · 22 reviewed · 1 flagged'), (chip('Scribe', 'agent'), '48 of 48', '71% kept unedited', '—', '6 notes sampled · 4 reviewed · 1 flagged'),
            (chip('Owner’s advisor', 'agent'), '24 of 24', '—', '—', '4 briefings sampled · all reviewed')]
    t = rows_table(['Agent', 'Test set', 'Drafts approved unchanged', 'Handed to a person', 'This week’s review'], rows)
    flagged = ''.join(f'<div style="display: flex; gap: 12px; align-items: center; padding: 10px 0; border-top: 1px solid var(--line)"><span>{chip(k, "red")}</span><div style="flex: 1 1 auto"><div style="font-weight: 600">{w}</div><div style="color: var(--text2)">{c}</div></div>{btn("Open", "neutral", 32)}</div>' for k, w, c in
                      [('Wrong fact', 'Follow-up · told a patient not to eat before a cleaning', 'Bright Smile · not in the clinic brain; the draft was approved · added to the test set'),
                       ('Missed', 'Scribe · left out a medicine the patient named', 'Smile Care Pokhara · added to the test set')])
    side = side_card('Weekly review', [kv2('Week', 'Sun 22 – Fri 27 Nov'), kv2('Sample', '40 conversations and notes, picked at random across live clinics'),
                                       kv2('What reviewers see', 'Names and phone numbers hidden. Every open is logged, and the clinic sees a review happened.'), meter(65, 'Reviewed this week'), note('26 of 40 reviewed')],
                     btn('Review the next one'))
    return pb('Agent quality · Normal', 'Agent quality', phead('Agent quality', 'Live agents across 3 clinics') + two_col(box('Scorecards', t, pad='16px 20px') + box('Flagged this week', flagged, pad='16px 20px', gap=0), side))


def review():
    msgs = (msg_agent('Namaste [Patient]. Reminder: your cleaning with Dr. Ritu Joshi is tomorrow, Thu 26 Nov at 10:30 am at Bright Smile, Baneshwor. Reply YES to confirm.', 'Follow-up agent', 'Tue 8:02 am · SMS · fixed template, level 2')
            + msg_in('Yes. Should I eat before I come?', 'Tue 8:40 am')
            + msg_agent('You’re confirmed. Please don’t eat for 2 hours before your cleaning.', 'Follow-up agent', 'Tue 9:15 am · level 1 draft, approved by Anita Karki'))
    conv = (f'<div style="display: flex; flex-direction: column; gap: 12px; padding: 16px; border-radius: 12px; background: var(--body)">{msgs}</div>'
            + note('Patient: [Patient] · phone •••• ••• •456 · names and numbers are hidden on purpose.'))
    rate = (f'<div style="display: flex; flex-direction: column; gap: 8px">{radio(False, "Right", "Nothing to fix")}{radio(True, "Wrong fact", "Said something the clinic brain doesn’t say")}'
            f'{radio(False, "Wrong tone", "")}{radio(False, "Should have handed off", "")}{radio(False, "Missed something urgent", "")}</div>'
            + field('What was wrong', inputbox('Eating advice isn’t in the clinic brain.'))
            + f'<label style="display: flex; gap: 8px; align-items: center">{checkbox(True, "Add to the Follow-up agent’s test set")}Add to the Follow-up agent’s test set</label>'
            + f'<label style="display: flex; gap: 8px; align-items: center">{checkbox(True, "Ask Bright Smile to answer it in its clinic brain")}Ask Bright Smile to answer it (a practitioner approves)</label>'
            + f'<div style="display: flex; gap: 8px">{btn("Save and next")}{btn("Skip", "plain")}</div>')
    inner = (f'<nav aria-label="Breadcrumb" style="font-size: 12px; color: var(--text2)"><a href="#" style="color: var(--text2)">Agent quality</a> / Review 27 of 40</nav>'
             + phead('Follow-up agent · Bright Smile', 'Sampled conversation · Tue 24 Nov')
             + two_col(box('Conversation', conv, pad='16px 20px'), box('Your review', rate, pad='16px 20px')
                       + note('Opened 9:02 am by Kiran Thapa. Logged. Bright Smile’s audit log shows “Zunkiree reviewed a conversation (names hidden)”.')))
    return pb('Agent quality · Review a conversation', 'Agent quality', inner)


def review_done():
    side = side_card('Weekly review', [kv2('Week', 'Sun 22 – Fri 27 Nov'), meter(100, 'Reviewed this week'), note('40 of 40 reviewed · 3 flagged')])
    body = box('', centre('check', 'green', 'This week’s sample is done', 'The next sample is picked on Sun 29 Nov. 3 flagged conversations went to the test sets.', btn('See flagged', 'neutral')), pad='24px 20px')
    return pb('Agent quality · Review done (empty)', 'Agent quality', phead('Agent quality', 'Live agents across 3 clinics') + two_col(body, side))


# ================================================================ Usage

USE = [('Bright Smile Dental Clinic', 2, '1,520 of 4,000', 38, '420 of 2,000', '—', '—', '1,140'), ('Smile Care Pokhara', 1, '2,520 of 3,000', 84, '610 of 1,000', '—', 'AI 1,000 · Mon 23 Nov', '1,830'),
       ('Dentique Bhaktapur', 1, '240 of 2,000', 12, '96 of 1,000', '—', '—', '210')]


def usage(cover=''):
    tiles = ('<div style="display: flex; gap: 12px">' + tile('AI used, all clinics', 'NPR 4,280', '48%', 'gray', 'of NPR 9,000 allowance') + tile('SMS sent', '1,126', '28%', 'gray', 'of 4,000 allowance')
             + tile('Call minutes', '0', 'Not on yet', 'gray', 'Phone agent not live') + tile('Cost to Zunkiree', 'NPR 3,180', 'Nov so far', 'gray', 'OpenAI and Aakash SMS') + '</div>')
    rows = [(link(n), str(b), money(a), pct_cell(p), s, c, f'<span style="color: var(--text2)">{t}</span>', money(k), iconbtn('more', 'More for ' + n)) for n, b, a, p, s, c, t, k in USE]
    t = rows_table(['Clinic', 'Branches', 'AI (NPR)', 'AI used', 'SMS', 'Call min', 'Top-ups', 'Our cost', ''], rows, right=(8,))
    side = side_card('Rules', [kv2('Allowance', 'Comes with the plan, per branch, each month'), kv2('Owner told', 'At 80% and 100%, in the app and by email'),
                               kv2('At 100%', 'Agents that work for the clinic wait. The Scribe keeps working.'), kv2('Raise by hand', 'Zunkiree only, with a reason. The owner is told.')])
    return pb('Usage · Normal', 'Usage', phead('Usage', 'November 2026 · resets 1 Dec', '', subtabs(['This month', 'October', 'September'], 'This month')) + tiles + box('', t, pad='8px 20px') + f'<div style="width: 480px">{side}</div>', cover)


def usage_raise():
    body = (f'<div>Smile Care Pokhara has used <strong>NPR 2,520 of NPR 3,000</strong> (84%) this month, including a NPR 1,000 top-up.</div>'
            + field('New AI allowance for November', inputbox('NPR 4,000'), 'Back to the plan’s NPR 2,000 on 1 Dec.')
            + field('Reason', inputbox('Scribe pilot week: extra notes agreed with Dr. Gurung'))
            + f'<label style="display: flex; gap: 8px; align-items: center">{checkbox(True, "Charge it")}Charge it on the December invoice</label>'
            + note('Dr. Sabina Gurung gets a notice. Saved to the platform log and the clinic’s audit log.'))
    return usage(dialog('Raise Smile Care Pokhara’s limit', body, btn('Cancel', 'plain') + btn('Raise it'), 560)).replace('Usage · Normal', 'Usage · Raise a limit (dialog)')


# ================================================================ Plans and billing

PB_TABS = ['Plans', 'Invoices']


def plans():
    inc = rows_table(['Per branch, each month', 'Included'], [('AI', money('2,000')), ('SMS', '1,000 messages'), ('Calls (when the phone agent is on)', '200 minutes'), ('WhatsApp and Viber', 'Included, at provider cost')])
    tops = rows_table(['Top-up', 'Price', 'Lasts'], [('AI NPR 1,000', money('[PRICE]'), 'To the end of the month'), ('500 SMS', money('[PRICE]'), 'To the end of the month'), ('100 call minutes', money('[PRICE]'), 'To the end of the month')])
    plan = box('Clinic plan', f'<div style="display: flex; align-items: baseline; gap: 8px"><span style="font-size: 28px; font-weight: 600">NPR [PRICE]</span><span style="color: var(--text2)">per branch, per month</span></div>' + inc,
               btn('Edit', 'neutral', 32), pad='16px 20px')
    side = side_card('Plan', [kv2('On it', '3 live clinics, 4 branches'), kv2('Prices', 'Set in CMD-61. Not final.'), kv2('A change', 'Applies from the next month')])
    return pb('Plans and billing · Plans', 'Plans and billing', phead('Plans and billing', 'One plan, per branch, with an allowance and top-ups', '', subtabs(PB_TABS, 'Plans'))
              + two_col(plan + box('Top-ups', tops, pad='16px 20px'), side))


INV = [('Bright Smile Dental Clinic', 'October 2026', '2', '[PRICE]', '—', chip('Paid · Fonepay · Sun 1 Nov', 'green')), ('Smile Care Pokhara', 'October 2026', '1', '[PRICE]', 'AI NPR 1,000', chip('Paid · bank transfer · Thu 5 Nov', 'green')),
       ('Dentique Bhaktapur', 'October 2026', '1', '[PRICE]', '—', chip('Overdue · 15 days', 'red'))]


def billing(cover=''):
    rows = [(link(c), m, b, money(f), t, s, btn('Mark paid', 'neutral', 32) if 'Overdue' in s else btn('Open', 'plain', 32)) for c, m, b, f, t, s in INV]
    side = side_card('Invoices', [kv2('Issued', 'On the 1st, for the month before'), kv2('Paid by', 'Fonepay QR in the app, or bank transfer marked here'), kv2('Overdue', 'The owner is reminded. Nothing is switched off.')])
    return pb('Plans and billing · Invoices', 'Plans and billing', phead('Plans and billing', 'Invoices to clinics', '', subtabs(PB_TABS, 'Invoices'))
              + box('', rows_table(['Clinic', 'Month', 'Branches', 'Plan', 'Top-ups', 'Status', ''], rows, right=(6,)), pad='8px 20px') + f'<div style="width: 480px">{side}</div>', cover)


def mark_paid():
    body = (field('Paid on', inputbox('Wed 25 Nov 2026')) + field('Amount', inputbox('NPR [PRICE]')) + field('Bank reference', inputbox('NIC Asia · 2511 0447 8812'))
            + note('Dentique Bhaktapur gets a receipt. Saved to the platform log.'))
    return billing(dialog('Mark October paid for Dentique Bhaktapur', body, btn('Cancel', 'plain') + btn('Mark paid'), 520)).replace('Invoices · Desktop', 'Invoices · Mark paid (dialog) · Desktop')


# ---------------------------------------------------------------- the clinic owner's side

def _smile_care(html):
    return (html.replace('Switch branch: Bright Smile, All branches', 'Switch branch: Smile Care Pokhara, All branches').replace('>Bright Smile</span>', '>Smile Care Pokhara</span>')
            .replace('>BS</span>', '>SC</span>').replace('>AS</span>', '>SG</span>').replace('>Dr. Anil Sharma</span>', '>Dr. Sabina Gurung</span>'))


def owner_plan(clinic='bs', cover='', state='Normal'):
    sc = clinic == 'sc'
    ai, aip, sms, smsp = ('NPR 2,520 of NPR 3,000', 84, '610 of 1,000', 61) if sc else ('NPR 1,520 of NPR 4,000', 38, '420 of 2,000', 21)
    use = (kv2('AI', f'{ai} {small(str(aip) + "%")}') + meter(aip, 'AI used this month') + kv2('SMS', f'{sms} {small(str(smsp) + "%")}') + meter(smsp, 'SMS used this month')
           + kv2('Calls', 'Not on yet') + note('Resets on 1 Dec.' + (' Includes your NPR 1,000 top-up of Mon 23 Nov.' if sc else '')))
    plan = side_card('Your plan', [kv2('Plan', 'Clinic, per branch'), kv2('Branches', '1 · Lakeside, Pokhara' if sc else '2 · Lalitpur and Baneshwor'),
                                   kv2('Each month', 'NPR [PRICE]'), kv2('Pay by', 'Fonepay QR, or bank transfer to Zunkiree')])
    inv = rows_table(['Month', 'Amount', 'Status', ''], [('October 2026', money('[PRICE]'), chip('Paid', 'green'), link('Receipt')), ('September 2026', money('[PRICE]'), chip('Paid', 'green'), link('Receipt'))], right=(3,))
    left = box('This month', use, btn('Buy a top-up', 'neutral', 32), pad='16px 20px') + box('Invoices', inv, pad='16px 20px')
    side = plan + side_card('When it runs out', [kv2('At 100%', 'Agents that work for the clinic wait until 1 Dec or a top-up. The Scribe keeps working.'), kv2('Questions', 'Ask Zunkiree; we reply within one working day.')])
    top = banner('You’ve used 84% of this month’s AI allowance.', 'Agents keep working until 100%. A top-up lasts to the end of the month.', 'Buy a top-up') if sc else ''
    html = sb('Settings plan', OW, state, settings_title() + shell('Plan and billing', OW, head('Plan and billing', 'What you pay Zunkiree and what it includes') + two_col(left, side)), top=top, cover=cover, phase='P7 · new')
    html = html.replace(f'Settings plan · Owner · {state} · P7 · new', f'Platform · Clinic side · Owner · Plan and billing · {state} · P7 · new')
    return _smile_care(html) if sc else html


def owner_topup():
    qr = (f'<div role="img" aria-label="Fonepay QR code for NPR [PRICE]" style="align-self: center; width: 200px; height: 200px; border-radius: 12px; border: 1px solid var(--line); display: flex; align-items: center; justify-content: center; color: #1b1b1b">{svg("qr", 120, 1.4)}</div>')
    body = (f'<div style="display: flex; flex-direction: column; gap: 8px">{radio(True, "AI NPR 1,000", "NPR [PRICE] · lasts to 30 Nov")}{radio(False, "500 SMS", "NPR [PRICE] · lasts to 30 Nov")}</div>'
            + qr + '<div style="text-align: center; color: var(--text2)">Scan with any bank app or Fonepay wallet. It’s added as soon as the payment arrives.</div>')
    return owner_plan('sc', dialog('Buy a top-up', body, btn('Cancel', 'plain') + btn('I’ve paid', 'neutral'), 480), 'Top-up (dialog, Fonepay)')


# ================================================================ phone (Zunkiree staff on the go)

def _pfix(html, title, active):
    hdr = (f'<header style="flex: 0 0 auto; display: flex; align-items: center; gap: 10px; height: 56px; box-sizing: border-box; padding: 0 16px; background: var(--body); border-bottom: 1px solid var(--line)">'
           f'<span style="flex: 0 0 32px; height: 32px; border-radius: 10px; background: var(--accent); color: #ffffff; display: flex; align-items: center; justify-content: center; font-weight: 700; font-size: 12px">Z</span>'
           f'<span style="flex: 1 1 auto; font-weight: 600">{title}</span></header>')
    items = ''.join(f'<a href="#"{" aria-current=\"page\"" if t == active else ""} style="flex: 1 1 0; height: 56px; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 2px; text-decoration: none; font-size: 12px; '
                    f'font-weight: {600 if t == active else 500}; color: {"var(--text)" if t == active else "var(--text2)"}"><span style="width: 56px; height: 28px; border-radius: 9999px; display: flex; align-items: center; justify-content: center; background: {"var(--neutral)" if t == active else "transparent"}">{svg(i, 22, 1.8)}</span>{t}</a>'
                    for t, i in [('Clinics', 'building'), ('Requests', 'inbox'), ('Usage', 'gauge')])
    nav = f'<nav aria-label="Main" style="flex: 0 0 auto; display: flex; padding: 4px 4px 20px; background: var(--card); border-top: 1px solid var(--line)">{items}</nav>'
    html = re.sub(r'<header style="flex: 0 0 auto; display: flex; align-items: center; gap: 8px; height: 56px.*?</header>', lambda m: hdr, html, count=1, flags=re.S)
    return re.sub(r'<nav aria-label="Main".*?</nav>', lambda m: nav, html, count=1, flags=re.S)


def pcardx(top, title, sub, act=''):
    return (f'<article style="border-radius: 12px; border: 1px solid var(--line); background: var(--card); padding: 16px; display: flex; flex-direction: column; gap: 8px">'
            f'<div style="display: flex; gap: 8px; align-items: center; flex-wrap: wrap">{top}</div><div style="font-weight: 600; font-size: 17px">{title}</div><div style="color: var(--text2); font-size: 14px">{sub}</div>{act}</article>')


def ph_requests():
    cards = ''.join(pcardx(chip(d, k) + small(c), w, who, pbtn('Open', 'neutral', True) if k != 'green' else '') for c, w, who, d, k in REQ[:3])
    return _pfix(pboard('Platform · Requests · Phone', OWN, section('Requests', cards, count='3')), 'ClinicMD Platform', 'Requests')


def ph_clinic():
    body = (f'<div><h1 style="margin: 0; font-size: 24px; font-weight: 600">Smile Care Pokhara</h1><div style="color: var(--text2); font-size: 14px">{chip("Live", "green")} Dental 1.4 · 1 branch</div></div>'
            + pcardx(chip('Over 80%', 'yellow'), 'AI NPR 2,520 of 3,000', 'Owner told Mon 23 Nov · top-up NPR 1,000 bought', meter(84, 'AI used this month') + pbtn('Raise the limit', 'neutral', True))
            + pcardx(small('SMS'), '610 of 1,000', 'Resets 1 Dec', meter(61, 'SMS used this month'))
            + pcardx(small('Agents'), 'Follow-up agent and Scribe', 'Running · 1 flagged in this week’s review', pbtn('Pause agents', 'plain', True)))
    return _pfix(pboard('Platform · Clinic · Phone', OWN, body), 'ClinicMD Platform', 'Clinics')


BOARDS = [
    ('PlatClinics', '', clinics), ('PlatClinicsLoading', '', clinics_loading), ('PlatClinicsError', '', clinics_error), ('PlatClinicsNoResults', '', clinics_none),
    ('PlatClinicNew', '', new_clinic), ('PlatClinicSetup', '', clinic_setup), ('PlatClinicChannel', '', connect_channel), ('PlatClinicLive', '', clinic_live), ('PlatRequests', '', requests),
    ('PlatPacks', '', packs), ('PlatPackChanges', '', pack_changes), ('PlatPackPrompts', '', pack_prompts), ('PlatPackRelease', '', pack_release), ('PlatPackBlocked', '', pack_blocked),
    ('PlatOwnerPackUpdate', '', owner_pack_update),
    ('PlatQuality', '', quality), ('PlatReview', '', review), ('PlatReviewDone', '', review_done), ('PlatUsage', '', usage), ('PlatUsageRaise', '', usage_raise),
    ('PlatPlans', '', plans), ('PlatBilling', '', billing), ('PlatBillingPaid', '', mark_paid),
    ('PlatOwnerPlan', '', owner_plan), ('PlatOwnerNotice', '', lambda: owner_plan('sc', state='84% used (notice)')), ('PlatOwnerTopUp', '', owner_topup),
    ('PhonePlatRequests', '', ph_requests), ('PhonePlatClinic', '', ph_clinic),
]

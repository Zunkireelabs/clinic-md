# Settings, the rest (Phase 3): Clinic and branches, Specialty pack, Resources, Services and prices, Payments, Team rules.
# Channels, AI and privacy and the Audit log are in settings.py / audit.py (approved).
# Decided (Sadin, 2026-11-25): the owner edits the clinic profile, PAN, logo and branches; a manager edits only their own branch's hours and
# closed dates; every change is in the audit log. The clinic edits pack labels, intake forms and the note template; AI prompts and image
# types stay with Zunkiree. One clinic price list, a branch may override a price and switch treatments on or off. Each year ClinicMD
# suggests Nepal's public holidays and the owner or branch manager ticks the closed ones. Earlier: receipts by default, IRD PAN bill mode
# as a setting (2026-11-23); Fonepay QR first; managers refund, owners reopen; logins live in Team, Team rules live here (2026-11-24).
# Lead's reading where nothing was decided: pack, payments and Team rules are edited by the owner; managers see them view-only.
# "Now" is Wed 25 Nov 2026. Holiday dates are drawn from the lead's memory and are NOT checked against the official calendar.
from kit import *
from agents import (FD, PR, MG, OW, RO, page, box, two_col, error_box, skel_box, skel_rows, side_card, kv2, centre, dialog, field, inputbox, radio, switch)
from settings import shell, head, subtabs, settings_title, vonly, tick, sheet
from patients import th, td, checkbox, toast
from cal import dd
import phone  # noqa: F401
from phone import pboard, pbtn, section, OWN

ICON.update({'plus': 'M12 5v14M5 12h14', 'chev': 'M9 6l6 6-6 6', 'doc': 'M6 3h9l4 4v14H6zM14 3v5h5M9 13h6M9 17h6',
             'grip': 'M9 6h.01M9 12h.01M9 18h.01M15 6h.01M15 12h.01M15 18h.01', 'upload': 'M12 20V8M7 13l5-5 5 5M4 4h16'})
TITLE = {FD: 'Front desk', MG: 'Manager', OW: 'Owner', RO: 'Read-only'}
BADGE = {FD: 6, MG: 6, OW: 9, RO: 0}


def sb(screen, role, state, inner, top='', cover='', phase='P3 · new', h=1000):
    return board(f'{screen} · {TITLE[role]} · {state} · {phase}', role, BADGE[role], page(inner, top), cover=cover, active='Settings', h=h)


def rows_table(cols, rows, right=()):
    h = ''.join(th(c, right=i in right) for i, c in enumerate(cols))
    b = ''.join('<tr style="border-top: 1px solid var(--line)">' + ''.join(td(v, right=i in right) for i, v in enumerate(r)) + '</tr>' for r in rows)
    return f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{h}</tr></thead><tbody>{b}</tbody></table>'


def kvrow(k, v, edit=''):
    return (f'<div style="display: flex; gap: 16px; align-items: center; padding: 12px 0; border-top: 1px solid var(--line)"><div style="flex: 0 0 180px; color: var(--text2)">{k}</div>'
            f'<div style="flex: 1 1 auto; min-width: 0">{v}</div>{edit}</div>')


def audit_note(t='Changes here are saved to the audit log with your name.'):
    return f'<div style="color: var(--text2); font-size: 12px">{t}</div>'


# ================================================================ Clinic and branches

CL_TABS = ['Profile', 'Branches and hours', 'Closed dates']
CL_SUB = 'The clinic\'s details, its branches, opening hours and closed days.'


def cl(role, tab, content, right=''):
    return settings_title() + shell('Clinic and branches', role, head('Clinic and branches', CL_SUB, right, subtabs(CL_TABS, tab)) + content)


def profile_box(role):
    e = btn('Edit', 'neutral', 32) if role == OW else ''
    logo = '<span style="width: 40px; height: 40px; border-radius: 10px; background: #1b1b1b; color: #ffffff; display: inline-flex; align-items: center; justify-content: center; font-weight: 700">BS</span>'
    rows = (kvrow('Logo', logo) + kvrow('Clinic name', 'Bright Smile Dental Clinic') + kvrow('Registered name', 'Bright Smile Dental Pvt. Ltd.')
            + kvrow('PAN', '<span style="font-variant-numeric: tabular-nums">609 812 457</span>') + kvrow('Main phone', '01-5523344')
            + kvrow('Email', 'hello@brightsmile.com.np') + kvrow('Web address for booking', 'app.clinicmd.pro/bright-smile-dental')
            + kvrow('Languages for patients', 'Nepali and English'))
    return box('Profile', rows, e, pad='16px 20px', gap=4)


def cl_profile(role=OW):
    side = side_card('Where this shows', [kv2('Patients see', 'Name and logo on booking pages, messages and receipts'), kv2('Receipts carry', 'Registered name and PAN')],
                     audit_note())
    r = vonly() if role != OW else ''
    return sb('Settings clinic', role, 'Profile' + (' (view only)' if role != OW else ''), cl(role, 'Profile', two_col(profile_box(role), side), r))


BRANCHES = [('Lalitpur', 'Jawalakhel, Lalitpur', 'Sun–Thu 9:00 am – 6:00 pm · Fri until 4:00 pm · Sat closed', '4 chairs', 'Suresh Bhandari'),
            ('Baneshwor', 'New Baneshwor, Kathmandu', 'Sun–Fri 10:00 am – 7:00 pm · Sat closed', '3 chairs', 'Mina Gurung')]


def branches_box(role, only=None):
    out = []
    for n, a, hrs, ch, m in BRANCHES:
        mine = role == OW or n == only
        act = btn('Edit hours', 'neutral', 32) if mine and role in (OW, MG) else (chip('View only') if role == MG else '')
        out.append(f'<div style="display: flex; gap: 16px; align-items: center; padding: 14px 0; border-top: 1px solid var(--line)"><div style="flex: 1 1 auto; min-width: 0">'
                   f'<div style="font-weight: 600">{n} <span style="color: var(--text2); font-weight: 400">· {a}</span></div><div>{hrs}</div>'
                   f'<div style="color: var(--text2); font-size: 12px">{ch} · manager {m}</div></div>{act}</div>')
    add = btn('Add branch', 'neutral', 32, 'plus') if role == OW else ''
    return box('Branches', ''.join(out), add, gap=4)


def cl_branches(role=OW, cover=''):
    side = side_card('Opening hours', [kv2('Used by', 'The calendar, online booking and the booking agent'), kv2('Practitioners\' shifts', 'Set per person in Team › Schedule, inside these hours')], audit_note())
    st = 'Branches' if not cover else 'Add branch (dialog)'
    return sb('Settings clinic', role, st, cl(role, 'Branches and hours', two_col(branches_box(role), side)), cover=cover)


def add_branch_dialog():
    body = (field('Branch name', inputbox('Bhaktapur')) + field('Address', inputbox('Suryabinayak, Bhaktapur'))
            + field('Copy opening hours from', dd('Lalitpur')) + field('Manager', dd('Choose later'))
            + '<div style="color: var(--text2); font-size: 12px">The new branch uses the clinic price list. Add its chairs in Resources before it takes bookings.</div>')
    return dialog('Add a branch', body, btn('Add branch') + btn('Cancel', 'neutral'), 520)


DAYS = [('Sunday', '9:00 am', '6:00 pm', True), ('Monday', '9:00 am', '6:00 pm', True), ('Tuesday', '9:00 am', '6:00 pm', True), ('Wednesday', '9:00 am', '6:00 pm', True),
        ('Thursday', '9:00 am', '6:00 pm', True), ('Friday', '9:00 am', '4:00 pm', True), ('Saturday', '', '', False)]


def hours_box(changed=False):
    out = []
    for d, a, z, on in DAYS:
        if changed and d == 'Friday':
            z = '3:00 pm'
        t = (f'{inputbox(a, "120px")}<span style="color: var(--text2)">to</span>{inputbox(z, "120px")}' if on else '<span style="color: var(--text2)">Closed</span>')
        out.append(f'<div style="display: flex; gap: 12px; align-items: center; padding: 10px 0; border-top: 1px solid var(--line)"><span style="flex: 0 0 120px; font-weight: 500">{d}</span>'
                   f'{switch(on, d + " open")}<span style="flex: 0 0 8px"></span>{t}</div>')
    lunch = (f'<div style="display: flex; gap: 12px; align-items: center; padding: 10px 0; border-top: 1px solid var(--line)"><span style="flex: 0 0 120px; font-weight: 500">Lunch</span>'
             f'{switch(True, "Lunch break")}<span style="flex: 0 0 8px"></span>{inputbox("1:00 pm", "120px")}<span style="color: var(--text2)">to</span>{inputbox("1:45 pm", "120px")}'
             f'<span style="color: var(--text2); font-size: 12px">No bookings start in this time</span></div>')
    foot = f'<div style="display: flex; gap: 8px; align-items: center; padding-top: 8px">{btn("Save hours")}{btn("Cancel", "neutral")}<span style="color: var(--text2); font-size: 12px">Applies from the date you choose next.</span></div>'
    return box('Lalitpur opening hours', ''.join(out) + lunch + foot, gap=4)


def cl_hours(cover='', state='Edit branch hours'):
    side = side_card('You can change', [kv2('Your branch', 'Lalitpur: hours and closed dates'), kv2('Not here', 'The clinic profile and other branches (Dr. Anil Sharma)')], audit_note())
    return sb('Settings clinic', MG, state, cl(MG, 'Branches and hours', two_col(hours_box(bool(cover)), side)), cover=cover)


def hours_clash():
    rows = ''.join(f'<div style="display: flex; gap: 12px; padding: 10px 0; border-top: 1px solid var(--line)"><span style="flex: 0 0 120px; font-variant-numeric: tabular-nums">{d}</span>'
                   f'<span style="flex: 1 1 auto">{p}<span style="display: block; color: var(--text2); font-size: 12px">{w}</span></span></div>'
                   for d, p, w in [('Fri 4 Dec, 3:15 pm', 'Sujata Rai · Filling', 'Dr. Ritu Joshi'), ('Fri 4 Dec, 3:30 pm', 'Bikash Thapa · Scaling', 'Kabita Lama'),
                                   ('Fri 11 Dec, 3:00 pm', 'Rajan K.C. · Braces review', 'Dr. Ritu Joshi')])
    body = (field('From', dd('Fri 4 Dec')) + f'<div><div style="font-weight: 600">3 bookings fall after 3:00 pm</div>{rows}</div>'
            + f'<div style="display: flex; gap: 8px; align-items: center">{chip("Follow-up agent", "agent")}<span>drafts a message to each patient offering a new time. You approve them in the Inbox.</span></div>')
    return cl_hours(dialog('Friday closes at 3:00 pm from Fri 4 Dec', body, btn('Save and move 3 bookings') + btn('Back', 'neutral'), 560), 'Hours change hits bookings (dialog)')


HOLIDAYS = [('Fri 25 Dec', 'Christmas', True, ''), ('Wed 30 Dec', 'Tamu Lhosar', False, ''), ('Mon 11 Jan', 'Prithvi Jayanti', True, ''),
            ('Fri 15 Jan', 'Maghe Sankranti', False, '6 bookings already made'), ('Sat 30 Jan', "Martyrs' Day", False, 'Saturday, closed anyway'),
            ('Fri 19 Feb', 'Democracy Day', True, '')]


def closed_box(role, changed=False):
    hol = ''.join(f'<div style="display: flex; gap: 12px; align-items: center; padding: 10px 0; border-top: 1px solid var(--line)">{checkbox(on or (changed and n == "Tamu Lhosar"), "Closed on " + n)}'
                  f'<span style="flex: 0 0 110px; font-variant-numeric: tabular-nums">{d}</span><span style="flex: 1 1 auto">{n}</span><span style="color: var(--text2); font-size: 12px">{note}</span></div>'
                  for d, n, on, note in HOLIDAYS)
    own = ''.join(f'<div style="display: flex; gap: 12px; align-items: center; padding: 10px 0; border-top: 1px solid var(--line)"><span style="flex: 0 0 140px; font-variant-numeric: tabular-nums">{d}</span>'
                  f'<span style="flex: 1 1 auto">{n}</span>{iconbtn("more", "More for " + n)}</div>'
                  for d, n in [('Sun 6 Dec', 'Staff training day'), ('Thu 24 Dec', 'Deep clean and equipment service')])
    a = btn('Add a closed day', 'neutral', 32, 'plus')
    return (box('Public holidays at Lalitpur', f'<div style="color: var(--text2)">Suggested by ClinicMD for 2083. Tick the days this branch closes.</div>{hol}', dd('Lalitpur') if role == OW else '', gap=4)
            + box('Other closed days', own, a, gap=4))


def cl_closed(role=MG, cover='', state='Closed dates', changed=False):
    side = side_card('When a day is closed', [kv2('Calendar', 'The day is blocked; no new bookings'), kv2('Booked patients', 'Listed for moving before you save'),
                                              kv2('Online booking', 'The day is not offered')], audit_note())
    top = tick('Tamu Lhosar (Wed 30 Dec) is now a closed day at Lalitpur. No bookings were affected.') if changed else ''
    return sb('Settings clinic', role, state, cl(role, 'Closed dates', (top + two_col(closed_box(role, changed), side)) if top else two_col(closed_box(role, changed), side)), cover=cover)


def closed_add():
    body = (field('Date', dd('Sun 6 Dec')) + f'<label style="display: flex; gap: 8px; align-items: center">{checkbox(False, "More than one day")}More than one day</label>'
            + field('Reason (staff see it)', inputbox('Staff training day')) + field('Branch', dd('Lalitpur'))
            + '<div style="padding: 10px 14px; border-radius: 10px; background: var(--neutral)">No bookings on this day yet. Online booking stops offering it as soon as you save.</div>')
    return cl_closed(MG, dialog('Add a closed day', body, btn('Close this day') + btn('Cancel', 'neutral'), 520), 'Add a closed day (dialog)')


def cl_loading():
    return sb('Settings clinic', OW, 'Loading', cl(OW, 'Profile', two_col(skel_rows(7), skel_box(120, '50%'))))


def cl_error():
    return sb('Settings clinic', OW, 'Error', cl(OW, 'Profile', error_box("Couldn't load the clinic settings", 'Nothing was changed. Check the connection and try again.')))


# ================================================================ Specialty pack

PK_TABS = ['Labels', 'Forms', 'Note template', 'AI and images']
PK_SUB = 'Dental pack. The words, forms and note layout your clinic uses. Zunkiree looks after the AI parts.'


def pk(role, tab, content):
    r = vonly() if role != OW else chip('Dental pack · version 1.4')
    return settings_title() + shell('Specialty pack', role, head('Specialty pack', PK_SUB, r, subtabs(PK_TABS, tab)) + content)


LABELS = [('Practitioner', 'Dentist', 'Dentists', 'Dr. Ritu Joshi is your dentist'), ('Resource', 'Chair', 'Chairs', 'Chair 2 is free at 3:00 pm'),
          ('Service', 'Treatment', 'Treatments', 'Book a treatment'), ('Visit', 'Appointment', 'Appointments', 'Your appointment is on Fri 27 Nov'),
          ('Plan', 'Treatment plan', 'Treatment plans', 'Step 2 of your treatment plan')]


def pk_labels(role=OW):
    ed = role == OW
    rows = [(f'<span style="color: var(--text2)">{g}</span>', inputbox(s, '180px') if ed else s, inputbox(p, '180px') if ed else p, f'<span style="color: var(--text2)">{e}</span>') for g, s, p, e in LABELS]
    t = rows_table(['ClinicMD word', 'Your word', 'Plural', 'How it reads'], rows)
    foot = f'<div style="display: flex; gap: 8px; padding-top: 8px">{btn("Save labels")}{btn("Back to pack words", "plain")}</div>' if ed else ''
    side = side_card('Where labels show', [kv2('Staff screens', 'Menus, buttons, headings'), kv2('Patients', 'Booking pages and messages, in Nepali and English')],
                     audit_note('Nepali words come with the pack. Ask Zunkiree to change them.'))
    return sb('Settings pack', role, 'Labels' + ('' if ed else ' (view only)'), pk(role, 'Labels', two_col(box('', t + foot, pad='8px 20px 16px'), side)))


FORMS = [('Medical history', 'Intake', 'Sent with every first booking', 'English, नेपाली', '14 Nov · Dr. Anil Sharma'),
         ('Consent for X-ray', 'Consent', 'Before any X-ray', 'English, नेपाली', '2 Oct · Dr. Anil Sharma'),
         ('Consent for extraction or surgery', 'Consent', 'Before the treatment', 'English, नेपाली', '2 Oct · Dr. Anil Sharma'),
         ('Braces agreement', 'Consent', 'Before braces are fitted', 'English', '19 Sep · Dr. Ritu Joshi'),
         ('Children: parent details', 'Intake', 'First booking for under-16s', 'English, नेपाली', 'From the pack')]


def pk_forms():
    rows = [(f'<a href="#" style="font-weight: 600; text-decoration: none">{n}</a>', chip(k), w, l, f'<span style="color: var(--text2)">{e}</span>') for n, k, w, l, e in FORMS]
    t = rows_table(['Form', 'Kind', 'When it\'s sent', 'Languages', 'Last changed'], rows)
    side = side_card('Signed forms', [kv2('Saved to', 'The patient\'s record, with the date and the version signed'), kv2('A changed form', 'New version for new signatures; old signatures keep their version')])
    return sb('Settings pack', OW, 'Forms', pk(OW, 'Forms', two_col(box('', t, btn('New form', 'neutral', 32, 'plus'), pad='16px 20px'), side)))


SECTIONS = [('Chief complaint', True, 'What the patient came for, in their words'), ('History', True, 'Medical alerts, medicines, allergies'),
            ('Findings', True, 'Teeth, gums, bite; tooth numbers in FDI'), ('X-ray and photo notes', True, 'Linked images'),
            ('Diagnosis', True, ''), ('Treatment done today', True, 'With tooth numbers and materials'), ('Plan', True, 'Next steps; turns into bookings'),
            ('Advice given', True, 'Aftercare sent to the patient'), ('Lab work', False, 'Crowns, dentures; off for this clinic')]


def pk_note():
    out = ''.join(f'<div style="display: flex; gap: 12px; align-items: center; padding: 10px 0; border-top: 1px solid var(--line)"><span style="color: #6a6a6a">{svg("grip", 16, 2.5)}</span>'
                  f'<span style="flex: 0 0 200px; font-weight: 500">{n}</span><span style="flex: 1 1 auto; color: var(--text2)">{d}</span>{switch(on, n + " in the note")}</div>' for n, on, d in SECTIONS)
    foot = f'<div style="display: flex; gap: 8px; padding-top: 8px">{btn("Save template")}{btn("Preview a note", "neutral")}</div>'
    side = side_card('How the Scribe uses it', [kv2('Draft notes', 'The Scribe fills these sections, in this order'), kv2('Sections that are off', 'Left out of drafts and the printed note'),
                                                 kv2('Practitioners', 'Can add a section to one note; the template stays')])
    return sb('Settings pack', OW, 'Note template', pk(OW, 'Note template', two_col(box('Consultation note', out + foot, gap=4), side)))


def pk_ai():
    rows = [('Consultation note', 'Turns the recording into the sections of your note template', 'OpenAI gpt-4o'), ('Transcript', 'Recording to text, Nepali and English', 'OpenAI whisper-1'),
            ('Image notes', 'Describes X-rays and photos for the practitioner to check', 'OpenAI gpt-4o')]
    t = rows_table(['Job', 'What it does', 'Model'], rows)
    img = ''.join(chip(x) + ' ' for x in ['Periapical X-ray', 'Bitewing', 'OPG', 'Intraoral photo', 'Extraoral photo'])
    body = (box('AI prompts', t + '<div style="color: var(--text2); font-size: 12px">Zunkiree writes and tests these prompts for every dental clinic. They change only after testing.</div>',
                chip('Set by Zunkiree'), pad='16px 20px')
            + box('Image types', f'<div style="display: flex; flex-wrap: wrap; gap: 6px">{img}</div>', chip('Set by Zunkiree')))
    side = side_card('Want something changed?', [kv2('', 'Tell us what the notes get wrong or what is missing. We reply within one working day.')], btn('Ask Zunkiree', 'neutral'))
    return sb('Settings pack', OW, 'AI and images (set by Zunkiree)', pk(OW, 'AI and images', two_col(body, side)))


# ================================================================ Resources

CHAIRS = [('Chair 1', 'Treatment chair', 'In use', ''), ('Chair 2', 'Treatment chair', 'Out of service', 'Pump repair, back Mon 30 Nov'), ('Chair 3', 'Treatment chair', 'In use', ''),
          ('Chair 4', 'Hygiene chair', 'In use', 'Scaling and polishing only'), ('X-ray room', 'Room', 'In use', 'OPG and periapical')]


def resources(state='normal'):
    if state == 'empty':
        content = box('', centre('calendar', 'gray', 'No chairs at Baneshwor yet', 'Add the branch\'s chairs and rooms before it takes bookings. The calendar shows one column per chair.', btn('Add a chair')), pad='24px 20px')
    else:
        rows = [(f'<span style="font-weight: 600">{n}</span>', k, chip(s, 'yellow') if s != 'In use' else chip(s, 'green'), f'<span style="color: var(--text2)">{x}</span>', iconbtn('more', 'More for ' + n)) for n, k, s, x in CHAIRS]
        content = box('', rows_table(['Name', 'Kind', 'Status', 'Note', ''], rows, right=(4,)), dd('Lalitpur'), pad='16px 20px')
    side = side_card('Chairs and rooms', [kv2('Calendar', 'One column per chair or room'), kv2('Out of service', 'No bookings; booked patients are listed for moving')])
    r = btn('Add a chair', 'neutral', 36, 'plus') if state != 'empty' else ''
    inner = settings_title() + shell('Resources', OW, head('Resources', 'Chairs and rooms per branch.', r) + two_col(content, side))
    return sb('Settings resources', OW, 'Empty (new branch)' if state == 'empty' else 'Lalitpur', inner)


# ================================================================ Services and prices

PRICES = [('Hygiene', [('Scaling and polishing', '30 min', 'NPR 2,000', 'NPR 2,000', 'NPR 1,800')]),
          ('Fillings', [('Filling, composite', '45 min', 'NPR 3,500', 'NPR 3,500', 'NPR 3,500'), ('Filling, GIC', '30 min', 'NPR 2,500', 'NPR 2,500', 'NPR 2,500')]),
          ('Root canals', [('Root canal, molar', '90 min', 'NPR 15,000', 'NPR 15,000', 'NPR 14,000'), ('Root canal, front tooth', '60 min', 'NPR 9,000', 'NPR 9,000', 'NPR 9,000')]),
          ('Orthodontics', [('Braces fitted, metal', '90 min', 'NPR 45,000', 'NPR 45,000', 'Off'), ('Braces review', '20 min', 'NPR 5,500', 'NPR 5,500', 'Off'),
                            ('Aligner check', '20 min', 'NPR 3,000', 'NPR 3,000', 'Off')]),
          ('Consultations', [('Consultation', '15 min', 'NPR 500', 'NPR 500', 'NPR 500')])]


def cell(v, base):
    if v == 'Off':
        return chip('Off')
    if v != base:
        return f'<span style="font-weight: 600">{v}</span> <span style="color: var(--text2); font-size: 12px">own price</span>'
    return f'<span style="color: var(--text2)">{v}</span>'


def price_table(sel=None):
    h = th('Treatment', w='280px') + th('Time') + th('Clinic price', right=True) + th('Lalitpur', right=True) + th('Baneshwor', right=True)
    body = []
    for cat, items in PRICES:
        body.append(f'<tr><td colspan="5" style="padding: 14px 12px 6px; font-weight: 700">{cat}</td></tr>')
        for n, t, p, l, bn in items:
            bg = 'background: rgba(0,0,0,0.03); ' if n == sel else ''
            body.append(f'<tr style="{bg}border-top: 1px solid var(--line)">{td("<a href=\"#\" style=\"text-decoration: none; font-weight: 500\">" + n + "</a>")}{td(t, muted=True)}'
                        f'{td(p, right=True)}{td(cell(l, p), right=True)}{td(cell(bn, p), right=True)}</tr>')
    return f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{h}</tr></thead><tbody>{"".join(body)}</tbody></table>'


def prices(cover='', state='Price list', sel=None):
    s = (f'<label style="display: flex; align-items: center; gap: 8px; width: 300px; height: 36px; box-sizing: border-box; padding: 0 12px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16); background: var(--card); color: #6a6a6a">'
         f'{svg("search", 16, 1.8)}<span>Find a treatment</span></label>')
    tools = f'<div style="display: flex; gap: 8px; align-items: center">{s}{dd("Category: all")}<span style="flex: 1 1 auto"></span><span style="color: var(--text2); font-size: 12px">38 treatments · 9 shown</span></div>'
    r = btn('Export', 'neutral', 36) + btn('Add treatment', 'primary', 36, 'plus')
    inner = settings_title() + shell('Services and prices', OW, head('Services and prices', 'One price list for the clinic. A branch can set its own price or switch a treatment off.', r)
                                     + box('', tools + price_table(sel), pad='16px 20px') + audit_note('A new price applies to new bookings. Bookings already made keep their price.'))
    return sb('Settings prices', OW, state, inner, cover=cover, h=1100)


def price_edit():
    br = ''.join(f'<div style="display: flex; gap: 12px; align-items: center; padding: 10px 0; border-top: 1px solid var(--line)"><span style="flex: 0 0 110px; font-weight: 500">{n}</span>'
                 f'{switch(True, "Offered at " + n)}<span style="flex: 0 0 8px"></span>{radio_s(own)}<span style="flex: 1 1 auto"></span>{inputbox(v, "140px") if own else ""}</div>'
                 for n, own, v in [('Lalitpur', False, ''), ('Baneshwor', True, 'NPR 14,000')])
    inner = (field('Name', inputbox('Root canal, molar')) + f'<div style="display: flex; gap: 12px">{field("Category", dd("Root canals"))}{field("Time", dd("90 min"))}</div>'
             + field('Clinic price', inputbox('NPR 15,000', '200px'), 'The price every branch uses unless it sets its own.')
             + f'<div><div style="font-weight: 600">Branches</div>{br}</div>'
             + field('Name for patients', inputbox('Root canal treatment (back tooth) · दाँतको जरा उपचार'), 'Shown on booking pages and receipts.')
             + '<div style="color: var(--text2); font-size: 12px">12 bookings from today onwards keep their price of NPR 15,000.</div>')
    return prices(sheet('Root canal, molar', inner, btn('Save') + btn('Cancel', 'neutral')), 'Edit a treatment (sheet)', 'Root canal, molar')


def radio_s(own):
    def o(t, on):
        return (f'<button type="button" aria-pressed="{"true" if on else "false"}" style="height: 28px; padding: 0 10px; border: 0; border-radius: 7px; font-size: 12px; font-weight: 500; '
                f'background: {"var(--card)" if on else "transparent"}; color: {"var(--text)" if on else "var(--text2)"}; box-shadow: {"0 1px 2px rgba(0,0,0,0.12)" if on else "none"}">{t}</button>')
    return f'<span role="group" aria-label="Price" style="display: inline-flex; padding: 2px; border-radius: 9px; background: var(--neutral)">{o("Clinic price", not own)}{o("Own price", own)}</span>'


def prices_empty():
    c = centre('doc', 'gray', 'No treatments yet', 'Start from the dental pack\'s list of 38 common treatments and set your prices, or add your own one by one.',
               btn('Start from the pack list') + btn('Add treatment', 'neutral'))
    inner = settings_title() + shell('Services and prices', OW, head('Services and prices', 'One price list for the clinic.') + box('', c, pad='24px 20px'))
    return sb('Settings prices', OW, 'Empty (new clinic)', inner)


def prices_loading():
    inner = settings_title() + shell('Services and prices', OW, head('Services and prices', 'One price list for the clinic.') + skel_rows(8))
    return sb('Settings prices', OW, 'Loading', inner)


# ================================================================ Payments

PY_TABS = ['Methods', 'Receipts and bills']


def py(role, tab, content, right=''):
    return settings_title() + shell('Payments', role, head('Payments', 'How patients pay, and the receipts they get.', right, subtabs(PY_TABS, tab)) + content)


def pay_methods(role=OW):
    def row(name, status, tone, detail, ctl, first=False):
        return (f'<div style="display: flex; gap: 16px; align-items: center; padding: 16px 0; {"" if first else "border-top: 1px solid var(--line)"}"><div style="flex: 1 1 auto; min-width: 0">'
                f'<div style="display: flex; gap: 8px; align-items: center"><span style="font-weight: 600">{name}</span>{chip(status, tone)}</div><div style="color: var(--text2)">{detail}</div></div>{ctl}</div>')
    ed = role == OW
    sw = (lambda on, n: switch(on, n)) if ed else (lambda on, n: '')
    body = (row('Cash', 'On', 'green', 'Counted in the daily closing.', sw(True, 'Cash'), True)
            + row('Fonepay QR', 'Connected', 'green', 'Merchant: Bright Smile Dental · a new QR for every payment, matched automatically. Connected by Zunkiree.', sw(True, 'Fonepay QR'))
            + row('Card', 'On', 'green', 'Your own card machine. Staff record the payment; ClinicMD does not connect to the machine.', sw(True, 'Card'))
            + row('Bank transfer', 'On', 'green', 'Staff record it once it shows in the bank.', sw(True, 'Bank transfer')))
    side = side_card('Refunds', [kv2('Who refunds', 'Managers and the owner, with a reason. Front desk can\'t.'), kv2('Reopening a closed day', 'Owner only, with a reason')],
                     audit_note('These rules are fixed for every clinic.'))
    return sb('Settings payments', role, 'Methods' + ('' if ed else ' (view only)'), py(role, 'Methods', two_col(box('', body, pad='4px 20px'), side), '' if ed else vonly()))


def receipts(cover='', state='Receipts and bills'):
    rows = (kvrow('Kind', 'Numbered receipt <span style="color: var(--text2)">· no VAT line</span>') + kvrow('Number format', '<span style="font-variant-numeric: tabular-nums">2083/84-00412</span> <span style="color: var(--text2)">· restarts each fiscal year, on 1 Shrawan</span>')
            + kvrow('Printed with', 'Bright Smile Dental Pvt. Ltd. · PAN 609 812 457') + kvrow('Note at the bottom', 'Thank you for visiting. Keep this receipt for your records.', btn('Edit', 'neutral', 32))
            + kvrow('Sent by', 'Chat or SMS link by default; printed on request'))
    pan = box('PAN bill mode', '<div>For clinics registered for this with the Inland Revenue Department. Receipts become numbered PAN bills, refunds become credit notes, and bills can\'t be changed after they are issued.</div>'
              + f'<div style="display: flex; gap: 8px; align-items: center">{chip("Off")}{btn("Ask to turn it on", "neutral", 32)}</div>')
    side = side_card('Preview', [f'<div style="padding: 12px; border-radius: 10px; border: 1px dashed rgba(0,0,0,0.2); font-size: 12px; line-height: 1.6">Bright Smile Dental Pvt. Ltd.<br>PAN 609 812 457<br>Receipt 2083/84-00412<br>Root canal, molar · NPR 15,000<br>Paid by Fonepay QR</div>'])
    return sb('Settings payments', OW, state, py(OW, 'Receipts and bills', two_col(box('', rows, pad='4px 20px') + pan, side)), cover=cover)


def pan_dialog():
    body = ('<div>Zunkiree checks your registration with you and turns it on from a date you choose. From then on:</div>'
            '<ul style="margin: 0; padding-left: 20px; display: flex; flex-direction: column; gap: 4px"><li>every payment gets a PAN bill with a new number series</li>'
            '<li>a refund is a credit note against the bill</li><li>an issued bill can\'t be edited or deleted</li></ul>'
            + field('Start from', dd('1 Paush 2083 (Wed 16 Dec)')) + '<div style="color: var(--text2); font-size: 12px">Receipts already given stay as they are.</div>')
    return receipts(dialog('Ask Zunkiree to turn on PAN bill mode', body, btn('Send request') + btn('Cancel', 'neutral'), 540), 'PAN bill mode request (dialog)')


# ================================================================ Team rules

def team_rules(role=OW):
    ed = role == OW
    v = (lambda t, w='120px': inputbox(t, w)) if ed else (lambda t, w='': t)
    leave = (kvrow('Leave year starts', '1 Shrawan') + kvrow('Annual leave', v('18 days')) + kvrow('Sick leave', v('12 days'))
             + kvrow('Who approves', 'The branch manager; the owner approves managers\' leave') + kvrow('Needs a note', 'Sick leave longer than 2 days'))
    att = (kvrow('Late after', v('10 minutes') + ' <span style="color: var(--text2)">past the shift start</span>') + kvrow('Check in by', 'PIN at the front desk, or the staff member\'s phone at the branch')
           + kvrow('Missed check-out', 'Flagged to the manager the next morning'))
    side = side_card('Used by', [kv2('Team › Leave', 'Balances and approvals'), kv2('Team › Attendance', 'Late and absent'), kv2('Payroll', 'Unpaid leave and absences')], audit_note())
    r = '' if ed else vonly()
    body = box('Leave', leave, gap=4) + box('Attendance', att, gap=4) + (f'<div style="display: flex; gap: 8px">{btn("Save")}{btn("Cancel", "neutral")}</div>' if ed else '')
    inner = settings_title() + shell('People and roles', role, head('Team rules', 'Leave and attendance rules for everyone. Logins and access levels are in Team.', r) + two_col(body, side))
    return sb('Settings team rules', role, 'Normal' + ('' if ed else ' (view only)'), inner)


# ================================================================ phone (owner)

def ph_closed():
    rows = ''.join(f'<label style="display: flex; gap: 12px; align-items: center; padding: 12px 16px; min-height: 44px; border-top: 1px solid var(--line)">{checkbox(on, "Closed on " + n)}'
                   f'<span style="flex: 1 1 auto"><span style="display: block; font-weight: 500">{n}</span><span style="display: block; color: var(--text2); font-size: 14px">{d}{(" · " + note) if note else ""}</span></span></label>'
                   for d, n, on, note in HOLIDAYS)
    body = (f'<div style="display: flex; flex-direction: column; gap: 4px"><h1 style="margin: 0; font-size: 24px; font-weight: 600">Closed dates</h1><p style="margin: 0; color: var(--text2); font-size: 14px">Lalitpur · public holidays suggested for 2083</p></div>'
            + f'<div style="margin: 0 -16px; background: var(--card); border-bottom: 1px solid var(--line)">{rows}</div>' + pbtn('Add a closed day', 'neutral', True, 'plus'))
    return pboard('Settings · Owner · Closed dates · Phone · P3 · new', OWN, body, 'More', back='Settings', back_title='Closed dates')


def ph_hours():
    rows = ''.join(f'<div style="display: flex; gap: 12px; align-items: center; padding: 12px 16px; min-height: 44px; border-top: 1px solid var(--line)"><span style="flex: 0 0 110px; font-weight: 500">{d}</span>'
                   f'<span style="flex: 1 1 auto; color: {"var(--text)" if on else "var(--text2)"}">{(a + " – " + z) if on else "Closed"}</span>{svg("chev", 18, 2, "#6a6a6a")}</div>' for d, a, z, on in DAYS)
    body = (f'<div style="display: flex; flex-direction: column; gap: 4px"><h1 style="margin: 0; font-size: 24px; font-weight: 600">Opening hours</h1><p style="margin: 0; color: var(--text2); font-size: 14px">Lalitpur · lunch 1:00 – 1:45 pm</p></div>'
            + f'<div style="margin: 0 -16px; background: var(--card); border-bottom: 1px solid var(--line)">{rows}</div>'
            + '<div style="color: var(--text2); font-size: 14px">Tap a day to change it. Bookings that fall outside new hours are listed before you save.</div>')
    return pboard('Settings · Owner · Opening hours · Phone · P3 · new', OWN, body, 'More', back='Settings', back_title='Opening hours')


BOARDS = [
    ('SetClinicProfileOwner', '', cl_profile), ('SetClinicProfileManager', '', lambda: cl_profile(MG)), ('SetClinicBranches', '', cl_branches),
    ('SetClinicAddBranch', '', lambda: cl_branches(OW, add_branch_dialog())), ('SetClinicHours', '', cl_hours), ('SetClinicHoursClash', '', hours_clash),
    ('SetClinicClosed', '', cl_closed), ('SetClinicClosedAdd', '', closed_add), ('SetClinicClosedSaved', '', lambda: cl_closed(MG, state='Holiday ticked (saved)', changed=True)),
    ('SetClinicLoading', '', cl_loading), ('SetClinicError', '', cl_error),
    ('SetPackLabels', '', pk_labels), ('SetPackLabelsManager', '', lambda: pk_labels(MG)), ('SetPackForms', '', pk_forms), ('SetPackNote', '', pk_note), ('SetPackAI', '', pk_ai),
    ('SetResources', '', resources), ('SetResourcesEmpty', '', lambda: resources('empty')),
    ('SetPrices', '', prices), ('SetPriceEdit', '', price_edit), ('SetPricesEmpty', '', prices_empty), ('SetPricesLoading', '', prices_loading),
    ('SetPayMethods', '', pay_methods), ('SetPayMethodsManager', '', lambda: pay_methods(MG)), ('SetReceipts', '', receipts), ('SetPanRequest', '', pan_dialog),
    ('SetTeamRules', '', team_rules), ('SetTeamRulesManager', '', lambda: team_rules(MG)),
    ('PhoneSetClosed', '', ph_closed), ('PhoneSetHours', '', ph_hours),
]

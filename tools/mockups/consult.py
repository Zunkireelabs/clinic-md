# Consultation (/bookings/:id/consultation), redesigned. Live at Bright Smile today (Phase 1 pilot), so nothing it does is lost:
# recorder + level meter + continue on phone, transcript, note that drafts itself (redraft / update / write yourself), X-ray and photo
# analysis, private notes, earlier visits, save to chart, complete visit.
# Added: consent as a step; a source for every line; a safety check against the chart before signing; plan -> next booking + aftercare;
# a signing line that says what was reviewed.
from kit import *
from agents import (PR, page, box, side_card, kv2, centre, dialog, field, inputbox, radio, switch)

ICON.update({'mic': 'M12 3a3 3 0 0 0-3 3v6a3 3 0 0 0 6 0V6a3 3 0 0 0-3-3zM5 11a7 7 0 0 0 14 0M12 18v3', 'stop': 'M7 7h10v10H7z',
             'pencil': 'M4 20h4L19 9l-4-4L4 16z', 'quote': 'M7 7h4v4H7zM7 11c0 3-1 4-3 5M15 7h4v4h-4zM15 11c0 3-1 4-3 5', 'play': 'M8 5v14l11-7z',
             'shield': 'M12 3l8 3v6c0 5-3.5 8-8 9-4.5-1-8-4-8-9V6z', 'phone2': 'M8 3h8v18H8zM11 18h2', 'calendar2': 'M4 6h16v14H4zM4 11h16M8 3v5M16 3v5'})

PAT = 'Suman Khadka'


def header(state):
    acts = {
        'ready': btn('Continue on phone', 'neutral', 36, 'phone2'),
        'recording': btn('Continue on phone', 'neutral', 36, 'phone2'),
        'drafting': btn('Continue on phone', 'neutral', 36, 'phone2'),
        'review': btn('Save to chart', 'neutral') + btn('Sign and complete visit'),
        'signed': btn('Open chart', 'neutral') + btn('Back to calendar'),
        'paused': btn('Save to chart', 'neutral') + btn('Sign and complete visit'),
        'error': btn('Continue on phone', 'neutral', 36, 'phone2'),
    }[state]
    alerts = chip('Allergy: penicillin', 'red') + chip('BP 150/95 on 12 Oct', 'yellow') + chip('Nervous about injections')
    return (f'<header style="display: flex; flex-direction: column; gap: 8px"><nav aria-label="Breadcrumb" style="font-size: 12px; color: var(--text2)"><a href="#" style="color: var(--text2)">Calendar</a> / Consultation</nav>'
            f'<div style="display: flex; align-items: center; gap: 12px"><div style="flex: 1 1 auto; min-width: 0"><h1 style="margin: 0; font-size: 24px; font-weight: 600">{PAT}</h1>'
            f'<div style="color: var(--text2)">41 · Extraction, upper right wisdom tooth (18) · Tue 24 Nov, 12:35 pm · Chair 2</div></div>'
            f'<div style="display: flex; gap: 8px; align-items: center">{acts}{iconbtn("more", "More actions")}</div></div>'
            f'<div style="display: flex; gap: 6px; flex-wrap: wrap">{alerts}</div></header>')


def meter(active=True):
    bars = [6, 10, 16, 12, 20, 14, 8, 18, 22, 12, 6, 14, 18, 10, 6, 12, 16, 8] if active else [4] * 18
    return '<div aria-hidden="true" style="display: flex; align-items: center; gap: 3px; height: 24px">' + ''.join(f'<span style="width: 3px; height: {h}px; border-radius: 2px; background: {"#1b1b1b" if active else "#c6c6c6"}"></span>' for h in bars) + '</div>'


def recorder(state):
    if state == 'ready':
        consent = (f'<div style="display: flex; flex-direction: column; gap: 10px; padding: 14px; border-radius: 10px; background: var(--body)"><div style="font-weight: 600">Ask Suman before you record</div>'
                   f'<div style="color: var(--text2)">“Is it all right if I record our talk? It helps me write your notes. Only the clinic sees it, and the recording is deleted 30 days after I sign the note.”</div>'
                   f'<div style="color: var(--text2); font-family: \'Noto Sans Devanagari\', sans-serif; line-height: 1.6">“हाम्रो कुराकानी रेकर्ड गर्दा हुन्छ? यसले तपाईंको नोट लेख्न मद्दत गर्छ।”</div>'
                   f'<div style="display: flex; gap: 8px">{btn("Suman agreed, start recording", "primary", 36, "mic")}{btn("Suman said no", "neutral")}</div></div>')
        return box('Record the consultation', consent + small('Uses this computer’s microphone. Or continue on your phone and record there.'))
    if state in ('recording',):
        return box('', f'<div style="display: flex; align-items: center; gap: 14px"><span style="width: 12px; height: 12px; border-radius: 9999px; background: #b3261e"></span>'
                       f'<div style="flex: 1 1 auto"><div style="font-weight: 600">Recording · 04:32</div><div style="color: var(--text2); font-size: 12px">Suman agreed at 12:36 pm · computer microphone</div></div>'
                       f'{meter()}{btn("Stop", "primary", 36, "stop")}</div>' + small('Keep this page open. The note drafts when you stop.'), pad='14px 20px')
    rec = '12:36–12:47 pm · 11 min · Suman agreed at 12:36 pm'
    return box('', f'<div style="display: flex; align-items: center; gap: 12px">{iconbtn("play", "Play the recording", 36)}<div style="flex: 1 1 auto"><div style="font-weight: 600">Recording</div>'
                   f'<div style="color: var(--text2); font-size: 12px">{rec}</div></div>{btn("Record more", "neutral", 32, "mic")}</div>', pad='12px 20px')


SECTIONS = [
    ('Complaint', 'Pain and swelling, upper right back, for 2 weeks. Worse when eating.', '“…it’s been hurting at the back for about two weeks, worse when I chew…”', '02:10'),
    ('Findings', 'Partly erupted 18 with pericoronitis. Tender on palpation. No trismus. No fever.', '“…the gum over the wisdom tooth is swollen, it’s only half through…”', '05:42'),
    ('Treatment today', 'Surgical extraction of 18 under local anaesthesia (2% lignocaine with adrenaline, 1 cartridge). Haemostasis achieved. 1 suture.', '“…one cartridge, lignocaine with adrenaline…”', '07:15'),
    ('Prescription', 'Amoxicillin 500 mg three times a day for 5 days. Paracetamol 500 mg as needed.', '“…I’ll give you an antibiotic for five days…”', '09:30'),
    ('Plan', 'Review in 7 days for suture removal. Aftercare instructions given.', '“…come back in a week and we’ll take the stitch out…”', '10:20'),
]


def note_section(name, text, src, t, state, edited=False):
    if state == 'drafting':
        return f'<div style="display: flex; flex-direction: column; gap: 6px; padding: 12px 0; border-top: 1px solid var(--line)"><span style="font-weight: 600">{name}</span>{sk("90%", 14)}{sk("60%", 14)}</div>'
    flag = ''
    if name == 'Prescription' and state == 'review':
        flag = (f'<div role="alert" style="display: flex; gap: 10px; padding: 10px 12px; border-radius: 10px; background: #fff1ef; border: 1px solid #ffc4be">'
                f'<span style="color: #76000c">{svg("alert", 18, 2.4)}</span><div style="flex: 1 1 auto"><div style="font-weight: 600; color: #76000c">Amoxicillin is a penicillin. Suman is allergic to penicillin.</div>'
                f'<div style="color: var(--text2); font-size: 13px">From his chart, recorded 3 Mar 2023 (rash). Check before you sign.</div>'
                f'<div style="display: flex; gap: 8px; margin-top: 8px">{btn("Change to azithromycin 500 mg once a day, 3 days", "neutral", 32)}{btn("Keep, I have checked", "plain", 32)}</div></div></div>')
    if name == 'Prescription' and state == 'signed':
        text = 'Azithromycin 500 mg once a day for 3 days. Paracetamol 500 mg as needed.'
        edited = True
    ed = chip('Edited by you') if edited else ''
    sig = '' if state in ('paused',) else (f'<a href="#" style="display: inline-flex; align-items: center; gap: 6px; font-size: 12px; color: var(--text2); text-decoration: none">{svg("quote", 13, 1.8)}'
                                             f'<span>{src}</span><span style="text-decoration: underline">{t}</span></a>')
    pencil = iconbtn('pencil', f'Edit {name}', 28) if state in ('review', 'paused') else ''
    body = (f'<div style="font-size: 15px">{text}</div>' if state != 'paused' else
            f'<div role="textbox" style="min-height: 44px; box-sizing: border-box; padding: 8px 10px; border-radius: 8px; border: 1px solid rgba(0,0,0,0.16); color: {"var(--text)" if name == "Complaint" else "#6a6a6a"}">{"Pain and swelling, upper right back, for 2 weeks." if name == "Complaint" else "Write here"}</div>')
    return (f'<div style="display: flex; flex-direction: column; gap: 6px; padding: 12px 0; border-top: 1px solid var(--line)"><div style="display: flex; align-items: center; gap: 8px">'
            f'<span style="font-weight: 600; flex: 1 1 auto">{name}</span>{ed}{pencil}</div>{body}{sig}{flag}</div>')


def note(state):
    tabs = ''.join(f'<a href="#"{" aria-current=\"page\"" if t == "Clinical note" else ""} style="height: 36px; display: inline-flex; align-items: center; text-decoration: none; font-weight: {600 if t == "Clinical note" else 500}; '
                   f'color: {"var(--text)" if t == "Clinical note" else "var(--text2)"}; border-bottom: 2px solid {"#1b1b1b" if t == "Clinical note" else "transparent"}">{t}</a>' for t in ('Clinical note', 'Transcript'))
    who = {'review': chip('Scribe drafted', 'agent') + small('12:48 pm · from 11 min of recording and the X-ray'),
           'signed': chip('AI drafted, reviewed by Dr. Ritu Joshi', 'agent') + small('Signed 12:55 pm · 1 section edited'),
           'paused': chip('Agents are paused', 'yellow') + small('The recording is kept. The Scribe drafts it when AI is back, or write the note now.'),
           'drafting': chip('Scribe is drafting', 'agent') + small('About 30 seconds'),
           'error': ''}.get(state, '')
    if state in ('ready', 'recording'):
        body = centre('mic', 'gray', 'Your note drafts itself after the recording', 'Talk as you normally do. When you stop, the Scribe drafts the note with a source for every line. You review and sign it.',
                      btn('Write the note yourself', 'plain'))
        return box('', f'<nav aria-label="Note or transcript" style="display: flex; gap: 20px; border-bottom: 1px solid var(--line)">{tabs}</nav>{body}', pad='8px 20px 16px')
    if state == 'error':
        body = centre('alert', 'red', 'The recording did not upload', 'It is safe on this computer. Check the connection and try again. Nothing has been lost.',
                      btn('Try again', 'primary') + btn('Write the note yourself', 'plain'))
        return box('', f'<nav aria-label="Note or transcript" style="display: flex; gap: 20px; border-bottom: 1px solid var(--line)">{tabs}</nav>{body}', pad='8px 20px 16px')
    secs = ''.join(note_section(n, tx, s, t, state, edited=(state == 'signed' and n == 'Prescription')) for n, tx, s, t in SECTIONS)
    nxt = ''
    if state in ('review', 'signed'):
        nxt = (f'<div style="display: flex; flex-direction: column; gap: 8px; padding: 12px; border-radius: 10px; background: var(--body)"><div style="font-weight: 600">From the plan</div>'
               f'<div style="display: flex; align-items: center; gap: 10px">{svg("calendar2", 16, 1.8)}<span style="flex: 1 1 auto">Review in 7 days: <strong>Tue 1 Dec, 12:15 pm</strong> is free with you</span>'
               f'{btn("Booked" if state == "signed" else "Book it", "neutral", 32)}</div>'
               f'<div style="display: flex; align-items: center; gap: 10px">{svg("spark", 16, 1.8)}<span style="flex: 1 1 auto">Aftercare check-in tomorrow, 9:00 am {chip("Follow-up agent", "agent")}</span>'
               f'{chip("On") if state == "signed" else switch(True, "Aftercare check-in")}</div></div>')
    return box('', f'<nav aria-label="Note or transcript" style="display: flex; gap: 20px; border-bottom: 1px solid var(--line)">{tabs}</nav>'
                   f'<div style="display: flex; align-items: center; gap: 8px; flex-wrap: wrap">{who}</div><div>{secs}</div>{nxt}', pad='8px 20px 16px', gap=12)


def rail(state):
    xr = (f'<div style="display: flex; gap: 12px"><div role="img" aria-label="X-ray of tooth 18, taken today" style="flex: 0 0 96px; height: 72px; border-radius: 8px; background: #2b2b2b"></div>'
          f'<div style="flex: 1 1 auto; display: flex; flex-direction: column; gap: 4px"><span style="font-weight: 600">X-ray · today 12:30 pm</span>'
          + (f'<span style="display: flex; gap: 6px; align-items: flex-start">{chip("Scribe", "agent")}<span style="font-size: 13px">Partly erupted 18, mesioangular. Roots close to the sinus floor. A suggestion: check it yourself.</span></span>'
             if state != 'paused' else '<span style="font-size: 13px; color: var(--text2)">Not analysed: agents are paused. It is analysed when AI is back.</span>')
          + '</div></div>')
    files = side_card('X-rays and photos', [xr], f'<div style="display: flex; gap: 8px">{btn("Add X-ray", "neutral", 32)}{btn("Add photo", "neutral", 32)}</div>')
    pat = side_card('Patient', [kv2('Last visit', '3 Nov · X-ray and check-up · Dr. Ritu Joshi'), kv2('Last plan', 'Extraction of 18 if symptoms persist'),
                                kv2('Medical', 'Allergy: penicillin (rash, 2023) · BP 150/95 on 12 Oct · no blood thinners'), kv2('Visits', '6 since 2023 · <a href="#">Open chart</a>')])
    priv = side_card('Private notes', [p2('Staff only. Not part of the clinical note or the AI draft.'),
                                       '<div style="min-height: 44px; box-sizing: border-box; padding: 8px 10px; border-radius: 8px; border: 1px solid rgba(0,0,0,0.16); color: #6a6a6a">Add a note</div>'])
    return pat + files + priv


def cons(state, cover=''):
    top = ''
    if state == 'paused':
        top = banner('Agents are paused.', 'The AI service is not responding. Recordings are kept and drafted when it is back. You can write the note now.', 'Details')
    if state == 'signed':
        tick = (f'<div role="status" style="display: flex; align-items: center; gap: 8px; padding: 10px 14px; border-radius: 10px; background: #bce0bb; color: #00490b">'
                f'{svg("check", 16, 2)}<span style="flex: 1 1 auto">Signed and saved to Suman’s chart. Visit completed. Review booked for Tue 1 Dec.</span><a href="#" style="color: #00490b; font-weight: 600">Undo</a></div>')
    else:
        tick = ''
    left = recorder('ready' if state == 'ready' else 'recording' if state == 'recording' else 'done') + note(state)
    inner = (header(state) + tick + f'<div style="display: grid; grid-template-columns: minmax(0, 1fr) 340px; gap: 24px; align-items: start">'
             f'<div style="display: flex; flex-direction: column; gap: 16px; min-width: 0">{left}</div><div style="display: flex; flex-direction: column; gap: 16px">{rail(state)}</div></div>')
    st = {'ready': 'Before recording (consent)', 'recording': 'Recording', 'drafting': 'Drafting', 'review': 'Draft to review (safety check)', 'signed': 'Signed',
          'paused': 'Agents paused (write by hand)', 'error': 'Error (upload)'}[state]
    return board(f'Consultation · Practitioner · {st} · P1 · changes', PR, 1, page(inner, top), cover=cover, active='Calendar', h=1000)


def sign_dialog():
    body = (p2('You are signing the note for Suman Khadka’s visit today. It is saved to his chart and the visit is marked completed.')
            + '<div style="display: flex; flex-direction: column; gap: 6px">'
            + kv2('Reviewed', '5 sections · 1 edited by you (prescription changed to azithromycin)')
            + kv2('Safety check', 'Penicillin allergy: resolved')
            + kv2('On the note', '“AI drafted, reviewed by Dr. Ritu Joshi”')
            + kv2('Next', 'Review Tue 1 Dec, 12:15 pm · aftercare check-in tomorrow, 9:00 am') + '</div>')
    return dialog('Sign and complete the visit?', body, btn('Cancel', 'plain') + btn('Sign and complete'), width=560).replace(
        'position: absolute; inset: 0; background: rgba(0,0,0,0.32)', 'position: absolute; inset: 0; z-index: 10; background: rgba(0,0,0,0.32)', 1)


def phone_dialog():
    body = (p2('Scan with your phone’s camera, or open clinicmd.pro/phone and type the code. Recordings and photos from the phone appear here.')
            + f'<div style="display: flex; gap: 20px; align-items: center"><div role="img" aria-label="QR code to pair your phone" style="flex: 0 0 140px; height: 140px; border-radius: 8px; '
              f'background: repeating-conic-gradient(#1b1b1b 0 25%, #ffffff 0 50%) 0 0 / 20px 20px; border: 8px solid #ffffff; outline: 1px solid var(--line)"></div>'
              f'<div style="display: flex; flex-direction: column; gap: 6px"><span style="color: var(--text2); font-size: 12px">Code</span><span style="font-size: 32px; font-weight: 600; letter-spacing: 0.12em; font-variant-numeric: tabular-nums">482 913</span>'
              f'<span style="color: var(--text2); font-size: 12px">Works for 10 minutes · only for this visit</span></div></div>')
    return dialog('Continue on your phone', body, btn('Copy link', 'neutral') + btn('Done', 'primary'), width=560).replace(
        'position: absolute; inset: 0; background: rgba(0,0,0,0.32)', 'position: absolute; inset: 0; z-index: 10; background: rgba(0,0,0,0.32)', 1)


BOARDS = [
    ('ConsultReady', '', lambda: cons('ready')), ('ConsultRecording', '', lambda: cons('recording')), ('ConsultDrafting', '', lambda: cons('drafting')),
    ('ConsultReview', '', lambda: cons('review')), ('ConsultSignDialog', '', lambda: cons('review', sign_dialog())), ('ConsultSigned', '', lambda: cons('signed')),
    ('ConsultPaused', '', lambda: cons('paused')), ('ConsultError', '', lambda: cons('error')), ('ConsultPhone', '', lambda: cons('ready', phone_dialog())),
]

# Patient side (390 wide, phone first; one desktop booking board). Carries the CLINIC's logo and colour, not ours (DESIGN-DIRECTION §2).
# Decided (Sadin, 2026-11-25): sign-in by phone + 6-digit SMS code, email code as fallback, no passwords; pages open in English with a
# one-tap Nepali switch, remembered; no deposit by default, a clinic setting can ask first-time online bookings for a Fonepay deposit.
# Earlier: Fonepay QR first (2026-11-23); forms sent as a link before the visit (2026-11-22); STOP works any time; consent wording from
# Settings › Channels; link pages do one thing, expire and can't be guessed (SITEMAP §5, CMD-63).
# Lead's choices: Bright Smile's clinic colour is shown as #0B6E69 (the clinic sets its own; the Settings profile needs a colour field).
# Nepali copy is the lead's and needs a native speaker's check before build. "Now" is Wed 25 Nov 2026.
from kit import *
from money import qr
import os, json

W = 390
CC = '#0B6E69'  # the clinic's colour (Bright Smile)
ICON.update({'chev': 'M9 6l6 6-6 6', 'back': 'M15 6l-6 6 6 6', 'check': 'M5 12l5 5 9-10', 'clock': 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 7v5l3 2',
             'pin': 'M12 21s-7-6.3-7-12a7 7 0 0 1 14 0c0 5.7-7 12-7 12zM12 11.5a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5z', 'doc': 'M6 3h9l4 4v14H6zM14 3v5h5M9 13h6M9 17h6',
             'cal': 'M4 6h16v14H4zM4 11h16M8 3v5M16 3v5', 'lock': 'M6 11h12v10H6zM8.5 11V8a3.5 3.5 0 0 1 7 0v3', 'globe': 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM3 12h18M12 3c3 3.5 3 14.5 0 18M12 3c-3 3.5-3 14.5 0 18'})


def frame(title, body, h=844, lang='EN', back=None, cover='', foot=''):
    import os as _o
    if _o.environ.get('MEASURE'):
        h = 2400
    elif _o.path.exists('heights.json'):
        h = json.load(open('heights.json')).get(title, h)
    sw = (f'<button type="button" aria-label="{"Switch to Nepali" if lang == "EN" else "Switch to English"}" style="flex: 0 0 auto; height: 44px; padding: 0 12px; border: 0; border-radius: 10px; background: transparent; '
          f'display: inline-flex; align-items: center; gap: 6px; font-weight: 500; color: var(--text)">{svg("globe", 18, 1.8)}{"नेपाली" if lang == "EN" else "English"}</button>')
    left = (f'<button type="button" aria-label="Back" style="width: 44px; height: 44px; margin-left: -10px; border: 0; background: transparent; display: flex; align-items: center; justify-content: center">{svg("back", 22, 2)}</button>'
            if back else '')
    top = (f'<header style="flex: 0 0 auto; display: flex; align-items: center; gap: 8px; height: 60px; box-sizing: border-box; padding: 0 12px 0 16px; background: #ffffff; border-bottom: 1px solid var(--line)">'
           f'{left}<span style="flex: 0 0 32px; height: 32px; border-radius: 9px; background: {CC}; color: #ffffff; display: flex; align-items: center; justify-content: center; font-weight: 700; font-size: 12px">BS</span>'
           f'<span style="flex: 1 1 auto; min-width: 0; font-weight: 600">Bright Smile Dental</span>{sw}</header>')
    f = (f'<footer style="flex: 0 0 auto; padding: 12px 16px 28px; background: #ffffff; border-top: 1px solid var(--line); display: flex; flex-direction: column; gap: 8px">{foot}</footer>' if foot else '')
    return f'''<!doctype html>
<html lang="{"en" if lang == "EN" else "ne"}">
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
a{{color:{CC}}}
button{{font:inherit;cursor:pointer}}
</style>
</helmet>
<div style="--body: #f6f6f4; --card: #ffffff; --line: rgba(0,0,0,0.08); --text: #000000; --text2: #474747; position: relative; width: {W}px; height: {h}px; overflow: hidden; display: flex; flex-direction: column; background: var(--body); color: var(--text); font-family: 'Figtree', 'Noto Sans Devanagari', -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, Helvetica, Arial, sans-serif; font-size: 16px; line-height: 1.5">{top}<main data-measure="1" style="flex: 1 1 auto; min-height: 0; overflow: hidden; padding: 20px 16px 24px; display: flex; flex-direction: column; gap: 20px">{body}</main>{f}{cover}</div>
</x-dc>
<script type="text/x-dc" data-dc-script data-props='{{"$preview":{{"width":{W},"height":{h}}}}}'>
class Component extends DCLogic {{
renderVals() {{
return {{}};
}}
}}
</script>
</body>
</html>
'''


def cbtn(t, kind='primary', full=True, disabled=False):
    bg, ink = {'primary': (CC, '#ffffff'), 'neutral': ('rgba(0,0,0,0.06)', '#000000'), 'plain': ('transparent', '#000000')}[kind]
    if disabled:
        bg, ink = 'rgba(0,0,0,0.06)', '#767676'
    return (f'<button type="button"{" disabled" if disabled else ""} style="{"width: 100%; " if full else ""}height: 48px; padding: 0 18px; border: 0; border-radius: 12px; font-weight: 600; font-size: 16px; '
            f'background: {bg}; color: {ink}">{t}</button>')


def h1(t, sub=''):
    s = f'<p style="margin: 0; color: var(--text2)">{sub}</p>' if sub else ''
    return f'<div style="display: flex; flex-direction: column; gap: 4px"><h1 style="margin: 0; font-size: 24px; font-weight: 600; line-height: 1.25">{t}</h1>{s}</div>'


def card(inner, pad='16px'):
    return f'<section style="padding: {pad}; border-radius: 14px; background: var(--card); border: 1px solid var(--line); display: flex; flex-direction: column; gap: 10px">{inner}</section>'


def kv(k, v):
    return f'<div style="display: flex; gap: 12px"><span style="flex: 0 0 96px; color: var(--text2)">{k}</span><span style="flex: 1 1 auto; font-weight: 500">{v}</span></div>'


def steps(n, total=3):
    return (f'<div aria-label="Step {n} of {total}" style="display: flex; gap: 6px">'
            + ''.join(f'<span style="flex: 1 1 0; height: 4px; border-radius: 9999px; background: {CC if i < n else "rgba(0,0,0,0.12)"}"></span>' for i in range(total)) + '</div>')


def inp(v, ph=False, label='', big=False):
    l = f'<span style="font-weight: 500">{label}</span>' if label else ''
    return (f'<label style="display: flex; flex-direction: column; gap: 6px">{l}<span style="display: flex; align-items: center; height: 52px; box-sizing: border-box; padding: 0 14px; border-radius: 12px; '
            f'border: 1px solid rgba(0,0,0,0.2); background: #ffffff; font-size: {22 if big else 16}px; letter-spacing: {"0.3em" if big else "0"}; color: {"#767676" if ph else "#000000"}">{v}</span></label>')


def appt(when='Fri 27 Nov, 10:30 am', what='Check-up and cleaning · 30 min', who='Kabita Lama, hygienist', where='Lalitpur · Jawalakhel', L=('Treatment', 'With', 'Where', 'Map')):
    return card(f'<div style="display: flex; gap: 10px; align-items: center"><span style="color: {CC}">{svg("cal", 20, 1.8)}</span><span style="font-size: 18px; font-weight: 600">{when}</span></div>'
                + kv(L[0], what) + kv(L[1], who) + kv(L[2], f'{where} <a href="#">{L[3]}</a>'))


# ---------------------------------------------------------------- Booking

TREAT = [('Check-up and cleaning', 'Scaling and polishing · 30 min', 'NPR 2,000'), ('Tooth pain or a broken tooth', 'Consultation first · 15 min', 'NPR 500'),
         ('Filling', '45 min', 'from NPR 2,500'), ('Braces or aligners', 'First consultation · 15 min', 'NPR 500'), ('Children\'s check-up', '20 min', 'NPR 800')]


def b_treat():
    rows = ''.join(f'<a href="#" style="display: flex; gap: 12px; align-items: center; padding: 14px 16px; min-height: 48px; border-top: 1px solid var(--line); text-decoration: none; color: var(--text)">'
                   f'<span style="flex: 1 1 auto"><span style="display: block; font-weight: 600">{n}</span><span style="display: block; color: var(--text2); font-size: 14px">{d}</span></span>'
                   f'<span style="font-variant-numeric: tabular-nums; color: var(--text2); font-size: 14px">{p}</span>{svg("chev", 18, 2, "#6a6a6a")}</a>' for n, d, p in TREAT)
    br = (f'<div role="radiogroup" aria-label="Branch" style="display: flex; gap: 8px">'
          + ''.join(f'<button type="button" role="radio" aria-checked="{"true" if on else "false"}" style="flex: 1 1 0; min-height: 48px; padding: 8px; border-radius: 12px; text-align: left; '
                    f'border: {"2px solid " + CC if on else "1px solid rgba(0,0,0,0.16)"}; background: #ffffff"><span style="display: block; font-weight: 600">{n}</span><span style="display: block; color: var(--text2); font-size: 13px">{a}</span></button>'
                    for n, a, on in [('Lalitpur', 'Jawalakhel', True), ('Baneshwor', 'New Baneshwor', False)]) + '</div>')
    body = (steps(1) + h1('Book an appointment', 'Choose a branch and what you need.') + br
            + f'<div style="margin: 0 -16px; background: #ffffff; border-bottom: 1px solid var(--line)">{rows}</div>'
            + '<div style="color: var(--text2); font-size: 14px">Not sure? Choose "Tooth pain" and the dentist will check. Prices are a guide; the dentist confirms the final price.</div>')
    return frame('Patient · Book · Choose treatment · Phone · alongside · changes', body, h=1000)


def slot(t, on=False, off=False):
    st = (f'background: {CC}; color: #ffffff; border: 0' if on else ('background: transparent; color: #9a9a9a; border: 1px dashed rgba(0,0,0,0.16); text-decoration: line-through' if off else 'background: #ffffff; color: #000000; border: 1px solid rgba(0,0,0,0.16)'))
    return f'<button type="button"{" disabled" if off else ""} aria-pressed="{"true" if on else "false"}" style="height: 48px; border-radius: 12px; font-weight: 600; font-variant-numeric: tabular-nums; {st}">{t}</button>'


def days(sel=1):
    ds = [('Thu', '26'), ('Fri', '27'), ('Sat', '28'), ('Sun', '29'), ('Mon', '30'), ('Tue', '1')]
    return ('<div style="display: flex; gap: 6px; margin: 0 -16px; padding: 0 16px; overflow: hidden">'
            + ''.join(f'<button type="button" aria-pressed="{"true" if i == sel else "false"}"{" disabled" if d == "Sat" else ""} style="flex: 0 0 56px; height: 64px; border-radius: 12px; '
                      f'border: {"0" if i == sel else "1px solid rgba(0,0,0,0.12)"}; background: {CC if i == sel else ("transparent" if d == "Sat" else "#ffffff")}; color: {"#ffffff" if i == sel else ("#9a9a9a" if d == "Sat" else "#000000")}; display: flex; flex-direction: column; align-items: center; justify-content: center">'
                      f'<span style="font-size: 13px">{d}</span><span style="font-size: 18px; font-weight: 600">{n}</span></button>' for i, (d, n) in enumerate(ds)) + '</div>')


def b_time(empty=False):
    who = (f'<label style="display: flex; flex-direction: column; gap: 6px"><span style="font-weight: 500">With</span><span style="display: flex; align-items: center; height: 48px; padding: 0 14px; border-radius: 12px; border: 1px solid rgba(0,0,0,0.2); background: #ffffff">'
           f'<span style="flex: 1 1 auto">Any hygienist (soonest)</span>{svg("down", 16, 2)}</span></label>')
    if empty:
        grid = card('<div style="font-weight: 600">No times left on Fri 27 Nov</div><div style="color: var(--text2)">The first free time is Sun 29 Nov at 9:30 am.</div>' + cbtn('Show Sun 29 Nov', 'neutral')
                    + '<div style="color: var(--text2); font-size: 14px">Or call 01-5523344 and we will try to fit you in.</div>')
    else:
        times = [('9:00', True), ('9:30', False), ('10:00', True), ('10:30', False), ('11:00', False), ('11:30', True), ('2:00', False), ('2:30', False), ('3:00', False)]
        grid = ('<div style="font-weight: 600">Morning</div><div style="display: grid; grid-template-columns: repeat(3, 1fr); gap: 8px">' + ''.join(slot(t, t == '10:30', off) for t, off in times[:6]) + '</div>'
                + '<div style="font-weight: 600">Afternoon</div><div style="display: grid; grid-template-columns: repeat(3, 1fr); gap: 8px">' + ''.join(slot(t, False, off) for t, off in times[6:]) + '</div>'
                + '<div style="color: var(--text2); font-size: 14px">Times are Nepal time. Closed on Saturdays.</div>')
    body = steps(2) + h1('Choose a time', 'Check-up and cleaning · 30 min · Lalitpur') + who + days() + grid
    foot = '' if empty else (f'<div style="display: flex; justify-content: space-between; font-size: 14px"><span>Fri 27 Nov, 10:30 am</span><span style="color: var(--text2)">NPR 2,000</span></div>' + cbtn('Continue'))
    return frame(f'Patient · Book · Choose a time{" · No times that day (empty)" if empty else ""} · Phone · alongside · changes', body, back=True, foot=foot, h=900)


def b_details(code=False, wrong=False):
    if not code:
        inner = (inp('98XXXXXXXX', True, 'Mobile number') + '<div style="color: var(--text2); font-size: 14px">We send a 6-digit code to check it\'s yours. Messages about this booking come to this number.</div>'
                 + inp('Your full name', True, 'Name') + f'<label style="display: flex; gap: 10px; align-items: flex-start; font-size: 14px"><span style="flex: 0 0 22px; height: 22px; border-radius: 6px; border: 2px solid #6a6a6a; box-sizing: border-box"></span>'
                 f'<span>Bright Smile may also send me offers and check-up reminders. <span style="color: var(--text2)">Optional. Reply STOP any time.</span></span></label>')
        foot = cbtn('Send code')
        st = 'Your details'
    else:
        err = ('<div role="alert" style="color: #76000c; font-size: 14px">That code doesn\'t match. You have 4 tries left.</div>' if wrong else '')
        inner = (f'<div>Enter the 6-digit code we sent to <b>98XX XXX 412</b>.</div>' + inp('4 8 1 0 7 2' if not wrong else '4 8 1 0 7 7', False, 'Code', True) + err
                 + '<div style="display: flex; justify-content: space-between; font-size: 14px"><a href="#">Send a new code</a><span style="color: var(--text2)">in 0:42</span></div>'
                 + '<a href="#" style="font-size: 14px">No SMS? Get the code by email instead</a>')
        foot = cbtn('Confirm booking')
        st = 'Code wrong (error)' if wrong else 'Enter code'
    body = steps(3) + h1('Your details' if not code else 'Check your phone', 'Fri 27 Nov, 10:30 am · Check-up and cleaning') + inner
    return frame(f'Patient · Book · {st} · Phone · alongside · changes', body, back=True, foot=foot, h=844)


def b_done(deposit=False):
    if deposit:
        dep = card(f'<div style="font-weight: 600">Pay NPR 500 to hold this time</div><div style="color: var(--text2)">Bright Smile asks first-time online bookings for a small deposit. It comes off your bill, and is refunded if you cancel by 6:00 pm the day before.</div>'
                   + cbtn('Pay NPR 500 with Fonepay') + '<div style="color: var(--text2); font-size: 14px">Not paid by 6:00 pm today? The time is released and we let you know.</div>')
        body = h1('Almost done', 'Your time is held until 6:00 pm today.') + appt() + dep
        return frame('Patient · Book · Deposit asked (clinic setting on) · Phone · alongside · new', body, h=900)
    ok = (f'<div style="display: flex; flex-direction: column; align-items: center; gap: 8px; padding: 8px 0"><span style="width: 56px; height: 56px; border-radius: 9999px; background: #bce0bb; color: #00490b; display: flex; align-items: center; justify-content: center">{svg("check", 28, 2.5)}</span>'
          f'<h1 style="margin: 0; font-size: 24px; font-weight: 600">You\'re booked</h1><p style="margin: 0; color: var(--text2); text-align: center">We sent the details to 98XX XXX 412. We\'ll remind you the day before.</p></div>')
    nxt = card('<div style="font-weight: 600">Before your visit</div><div>Please fill in the short medical history form. It takes about 3 minutes.</div>' + cbtn('Fill in the form', 'neutral'))
    body = ok + appt() + nxt + '<div style="display: flex; gap: 8px">' + cbtn('Add to calendar', 'plain', False) + cbtn('Change or cancel', 'plain', False) + '</div>'
    return frame('Patient · Book · Booked · Phone · alongside · changes', body, h=1000)


def b_desktop():
    import re as _re
    left = b_time()
    inner = _re.search(r'<main[^>]*>(.*)</main>', left, _re.S).group(1)
    summ = card(f'<div style="font-weight: 600; font-size: 17px">Your booking</div>' + kv('Branch', 'Lalitpur') + kv('Treatment', 'Check-up and cleaning') + kv('Time', 'Fri 27 Nov, 10:30 am') + kv('Price', 'NPR 2,000') + cbtn('Continue'))
    html = frame('Patient · Book · Choose a time · Desktop · alongside · changes', '', h=900)
    page = (f'<div style="width: 100%; max-width: 960px; margin: 0 auto; display: grid; grid-template-columns: minmax(0, 1fr) 320px; gap: 32px; align-items: start">'
            f'<div style="display: flex; flex-direction: column; gap: 20px">{inner}</div>{summ}</div>')
    html = html.replace(f'width: {W}px;', 'width: 1280px;').replace('"width":390', '"width":1280').replace('padding: 20px 16px 24px; display: flex; flex-direction: column; gap: 20px">', 'padding: 32px 24px; display: flex; flex-direction: column; gap: 20px">' + page, 1)
    return html


# ---------------------------------------------------------------- Sign-in and account

def s_phone():
    body = (h1('Sign in', 'See your appointments, forms and receipts at Bright Smile.') + inp('98XXXXXXXX', True, 'Mobile number')
            + '<div style="color: var(--text2); font-size: 14px">We send a 6-digit code by SMS. No password needed.</div>' + '<a href="#" style="font-size: 14px">Use email instead</a>')
    return frame('Patient · Sign in · Phone number · Phone · P3 · changes', body, foot=cbtn('Send code'))


def s_expired():
    body = (h1('Check your phone') + '<div>Enter the 6-digit code we sent to <b>98XX XXX 412</b>.</div>' + inp('', True, 'Code', True)
            + '<div role="alert" style="padding: 12px 14px; border-radius: 12px; background: #ffe9e6; color: #76000c">Too many tries. For your safety, sign-in is paused for 15 minutes. You can still call the clinic on 01-5523344.</div>')
    return frame('Patient · Sign in · Locked after 5 tries (error) · Phone · P3 · new', body, foot=cbtn('Send a new code', disabled=True))


def account():
    up = appt()
    fam = (f'<div style="margin: 0 -16px; background: #ffffff; border-bottom: 1px solid var(--line)">'
           + ''.join(f'<a href="#" style="display: flex; gap: 12px; align-items: center; padding: 14px 16px; min-height: 48px; border-top: 1px solid var(--line); text-decoration: none; color: var(--text)">'
                     f'<span style="flex: 1 1 auto"><span style="display: block; font-weight: 600">{n}</span><span style="display: block; color: var(--text2); font-size: 14px">{d}</span></span>{r}{svg("chev", 18, 2, "#6a6a6a")}</a>'
                     for n, d, r in [('Medical history form', 'Before Fri 27 Nov · 3 minutes', chip('To fill in', 'yellow')), ('Receipt 2083/84-00398', 'Fri 30 Oct · NPR 3,500', ''),
                                     ('Aarav Rai (son)', 'Children\'s check-up · Sun 6 Dec, 4:00 pm', '')]) + '</div>')
    body = (h1('Hello, Sujata', 'Bright Smile Dental · signed in as 98XX XXX 412') + '<h2 style="margin: 0; font-size: 18px">Next appointment</h2>' + up
            + f'<div style="display: flex; gap: 8px">{cbtn("Change", "neutral", False)}{cbtn("Cancel", "plain", False)}</div>' + '<h2 style="margin: 0; font-size: 18px">For you and your family</h2>' + fam
            + cbtn('Book another appointment', 'neutral') + '<a href="#" style="font-size: 14px">Messages and privacy</a>')
    return frame('Patient · My account · Phone · P3 · changes', body, h=1200)


# ---------------------------------------------------------------- Link pages

def l_confirm(done=False, lang='EN'):
    if lang == 'NE':
        body = (h1('तपाईंको अपोइन्टमेन्ट', 'सुजाता राई') + appt('शुक्रबार, २७ नोभेम्बर, बिहान १०:३०', 'दाँत जाँच र सफाइ · ३० मिनेट', 'कबिता लामा', 'ललितपुर · जावलाखेल', ('उपचार', 'जाँच गर्ने', 'ठाउँ', 'नक्सा'))
                + '<div style="color: var(--text2); font-size: 14px">यो लिङ्क एक पटक मात्र र ४८ घण्टाभित्र प्रयोग गर्न सकिन्छ।</div>')
        foot = cbtn('म आउँछु') + cbtn('समय परिवर्तन गर्नुहोस्', 'neutral') + cbtn('रद्द गर्नुहोस्', 'plain')
        return frame('Patient · Link · Confirm · Nepali · Phone · P2 · new', body, lang='NE', foot=foot, h=900)
    if done:
        ok = (f'<div style="display: flex; gap: 12px; align-items: center; padding: 14px 16px; border-radius: 14px; background: #bce0bb; color: #00490b">{svg("check", 22, 2.5)}'
              f'<span><b>Thank you, you\'re confirmed.</b> See you on Friday.</span></div>')
        body = ok + appt() + '<div style="color: var(--text2); font-size: 14px">Need to change it? Reply to our SMS or call 01-5523344.</div>'
        return frame('Patient · Link · Confirm · Confirmed · Phone · P2 · new', body, h=844)
    body = (h1('Your appointment', 'For Sujata Rai') + appt() + '<div style="color: var(--text2); font-size: 14px">This link works once and for 48 hours. It only shows this appointment.</div>')
    foot = cbtn("I'll be there") + cbtn('Change the time', 'neutral') + cbtn('Cancel', 'plain')
    return frame('Patient · Link · Confirm · Phone · P2 · new', body, foot=foot, h=900)


def l_resched():
    times = [('9:30 am', False), ('11:00 am', True), ('2:00 pm', False), ('3:30 pm', False)]
    grid = '<div style="display: grid; grid-template-columns: 1fr 1fr; gap: 8px">' + ''.join(slot(t, on) for t, on in times) + '</div>'
    body = (h1('Choose a new time', 'Check-up and cleaning with Kabita Lama · now Fri 27 Nov, 10:30 am') + days(3) + grid
            + '<div style="color: var(--text2); font-size: 14px">Your current time stays booked until you choose a new one.</div>')
    return frame('Patient · Link · Change the time · Phone · P5 · new', body, back=True, foot=cbtn('Move to Sun 29 Nov, 11:00 am'), h=900)


def l_cancel():
    sheet = (f'<div style="position: absolute; inset: 0; background: rgba(0,0,0,0.32); display: flex; align-items: flex-end; z-index: 10">'
             f'<div role="dialog" aria-modal="true" aria-labelledby="cx" style="width: 100%; box-sizing: border-box; padding: 8px 16px 32px; border-radius: 18px 18px 0 0; background: #ffffff; display: flex; flex-direction: column; gap: 14px">'
             f'<div style="align-self: center; width: 40px; height: 4px; border-radius: 9999px; background: #c6c6c6"></div>'
             f'<h2 id="cx" style="margin: 0; font-size: 20px; font-weight: 600">Cancel Fri 27 Nov, 10:30 am?</h2>'
             f'<div style="color: var(--text2)">The time goes to someone else. You can book again any time.</div>'
             f'<label style="display: flex; flex-direction: column; gap: 6px"><span style="font-weight: 500">Reason (optional)</span><span style="display: flex; align-items: center; height: 48px; padding: 0 14px; border-radius: 12px; border: 1px solid rgba(0,0,0,0.2)">Choose a reason {svg("down", 16, 2)}</span></label>'
             f'{cbtn("Yes, cancel it")}{cbtn("Keep my appointment", "neutral")}</div></div>')
    body = h1('Your appointment', 'For Sujata Rai') + appt()
    return frame('Patient · Link · Cancel (sheet) · Phone · P2 · new', body, cover=sheet, h=844)


def l_expired():
    body = (f'<div style="display: flex; flex-direction: column; align-items: center; text-align: center; gap: 10px; padding: 40px 8px"><span style="width: 56px; height: 56px; border-radius: 9999px; background: #e2e2e2; display: flex; align-items: center; justify-content: center">{svg("lock", 24, 2)}</span>'
            f'<h1 style="margin: 0; font-size: 22px; font-weight: 600">This link has expired</h1><p style="margin: 0; color: var(--text2)">For your privacy, links work for a short time only. Sign in to see your appointments, or call us.</p></div>'
            + cbtn('Sign in with your phone') + cbtn('Call 01-5523344', 'neutral'))
    return frame('Patient · Link · Expired or already used · Phone · P2 · new', body)


def l_pay(paid=False):
    if paid:
        ok = (f'<div style="display: flex; gap: 12px; align-items: center; padding: 14px 16px; border-radius: 14px; background: #bce0bb; color: #00490b">{svg("check", 22, 2.5)}<span><b>Paid. Thank you.</b> NPR 7,500 by Fonepay.</span></div>')
        rc = card('<div style="font-weight: 600">Receipt 2083/84-00415</div>' + kv('Date', 'Wed 25 Nov 2026') + kv('For', 'Root canal, molar (balance)') + kv('Paid', 'NPR 7,500')
                  + kv('Clinic', 'Bright Smile Dental Pvt. Ltd. · PAN 609 812 457') + cbtn('Save receipt (PDF)', 'neutral'))
        return frame('Patient · Link · Pay · Paid with receipt · Phone · P5 · new', ok + rc, h=900)
    due = card('<div style="color: var(--text2)">Amount due</div><div style="font-size: 32px; font-weight: 600; font-variant-numeric: tabular-nums">NPR 7,500</div>'
               + kv('For', 'Root canal, molar · 18 Nov') + kv('Already paid', 'NPR 7,500') + kv('Patient', 'Sujata Rai'))
    qbox = card('<div style="font-weight: 600">Pay with Fonepay</div><div style="color: var(--text2); font-size: 14px">Open your bank or wallet app and scan, or tap the button on this phone.</div>'
              f'<div role="img" aria-label="Fonepay QR code for NPR 7,500" style="align-self: center">{qr(180)}</div>'
              + cbtn('Open my bank app') + '<div style="color: var(--text2); font-size: 14px">The QR is for this amount only and expires in 15 minutes.</div>')
    return frame('Patient · Link · Pay · Phone · P5 · new', h1('Pay your balance', 'Bright Smile Dental') + due + qbox, h=1000)


def l_form():
    q = lambda t, opts, sel: (f'<fieldset style="border: 0; padding: 0; margin: 0; display: flex; flex-direction: column; gap: 8px"><legend style="font-weight: 600; padding: 0 0 8px">{t}</legend>'
                              + ''.join(f'<label style="display: flex; gap: 10px; align-items: center; min-height: 44px; padding: 0 14px; border-radius: 12px; border: {"2px solid " + CC if o == sel else "1px solid rgba(0,0,0,0.16)"}; background: #ffffff">{o}</label>' for o in opts) + '</fieldset>')
    body = (f'<div style="display: flex; justify-content: space-between; font-size: 14px; color: var(--text2)"><span>Medical history · question 3 of 9</span><span>Saved</span></div>'
            + f'<div aria-label="Question 3 of 9" style="height: 4px; border-radius: 9999px; background: rgba(0,0,0,0.12)"><div style="width: 33%; height: 4px; border-radius: 9999px; background: {CC}"></div></div>'
            + q('Are you allergic to any medicines?', ['No', 'Yes', 'I\'m not sure'], 'Yes')
            + inp('Penicillin, a rash', False, 'Which ones, and what happens?')
            + '<div style="color: var(--text2); font-size: 14px">Your answers go only to Bright Smile\'s dental team and are kept in your record.</div>')
    return frame('Patient · Link · Form (medical history) · Phone · P3 · new', body, back=True, foot=cbtn('Next'), h=900)


def l_consent():
    body = (h1('Consent for X-ray', 'Sujata Rai · before your visit on Fri 27 Nov')
            + card('<div>The dentist may take one or two small X-rays of your teeth to check for decay or infection. The dose is very low. Tell us if you might be pregnant.</div>'
                   '<a href="#" style="font-size: 14px">Read the full form (1 page)</a>')
            + '<label style="display: flex; gap: 10px; align-items: flex-start"><span style="flex: 0 0 22px; height: 22px; border-radius: 6px; background: ' + CC + '; display: inline-flex; align-items: center; justify-content: center; color: #fff">' + svg('check', 14, 3) + '</span><span>I have read this and agree.</span></label>'
            + '<div style="display: flex; flex-direction: column; gap: 6px"><span style="font-weight: 500">Sign with your finger</span><div role="img" aria-label="Signature area with a signature" style="height: 140px; border-radius: 12px; border: 1px dashed rgba(0,0,0,0.3); background: #ffffff; display: flex; align-items: center; justify-content: center; font-family: cursive; font-size: 28px; color: #1b1b1b">S. Rai</div>'
            + '<a href="#" style="font-size: 14px">Clear</a></div>')
    return frame('Patient · Link · Consent with signature · Phone · P3 · new', body, back=True, foot=cbtn('Sign and send'), h=1000)


def l_summary():
    body = (h1('Your visit today', 'Wed 25 Nov · Dr. Ritu Joshi · Lalitpur')
            + card('<div style="font-weight: 600">What we did</div><div>Cleaned the root canal of your lower right back tooth (46) and put in a temporary filling.</div>')
            + card('<div style="font-weight: 600">Looking after it</div><ul style="margin: 0; padding-left: 20px; display: flex; flex-direction: column; gap: 4px"><li>Don\'t eat for 1 hour.</li>'
                   '<li>Chew on the left side until the crown is fitted.</li><li>Some soreness for 2–3 days is normal. Paracetamol helps.</li><li>Call us if the swelling grows or you get a fever.</li></ul>')
            + card('<div style="font-weight: 600">Next visit</div><div>Crown fitting · Wed 9 Dec, 11:00 am</div>' + cbtn('Change the time', 'neutral'))
            + '<div style="color: var(--text2); font-size: 14px">Written by Dr. Ritu Joshi with the help of an AI assistant, and checked by her.</div>')
    return frame('Patient · Link · Visit summary and aftercare · Phone · P4 · new', body, h=1100)


def l_stop():
    def row(n, d, on):
        sw = (f'<span role="switch" aria-checked="{"true" if on else "false"}" aria-label="{n}" style="flex: 0 0 auto; position: relative; width: 44px; height: 26px; border-radius: 9999px; background: {CC if on else "#c6c6c6"}">'
              f'<span style="position: absolute; top: 3px; left: {21 if on else 3}px; width: 20px; height: 20px; border-radius: 9999px; background: #ffffff"></span></span>')
        return f'<div style="display: flex; gap: 12px; align-items: center; padding: 14px 16px; min-height: 48px; border-top: 1px solid var(--line)"><span style="flex: 1 1 auto"><span style="display: block; font-weight: 600">{n}</span><span style="display: block; color: var(--text2); font-size: 14px">{d}</span></span>{sw}</div>'
    lst = (f'<div style="margin: 0 -16px; background: #ffffff; border-bottom: 1px solid var(--line)">{row("Appointment messages", "Confirmations, reminders, changes. We recommend keeping these on.", True)}'
           f'{row("Offers and check-up reminders", "Turned off just now", False)}</div>')
    ok = f'<div role="status" style="padding: 12px 14px; border-radius: 12px; background: #bce0bb; color: #00490b">You won\'t get offers or check-up reminders from Bright Smile any more.</div>'
    body = h1('Messages from Bright Smile', 'To 98XX XXX 412') + ok + lst + '<div style="color: var(--text2); font-size: 14px">You can also reply STOP to any SMS. Change your mind any time here or at the clinic.</div>'
    return frame('Patient · Link · Stop messages · Phone · P2 · new', body)


BOARDS = [
    ('PatBookTreat', '', b_treat), ('PatBookTime', '', b_time), ('PatBookNoTimes', '', lambda: b_time(True)), ('PatBookDetails', '', b_details),
    ('PatBookCode', '', lambda: b_details(True)), ('PatBookCodeWrong', '', lambda: b_details(True, True)), ('PatBookDone', '', b_done), ('PatBookDeposit', '', lambda: b_done(True)),
    ('PatBookDesktop', '', b_desktop),
    ('PatSignIn', '', s_phone), ('PatSignInLocked', '', s_expired), ('PatAccount', '', account),
    ('PatLinkConfirm', '', l_confirm), ('PatLinkConfirmed', '', lambda: l_confirm(True)), ('PatLinkConfirmNe', '', lambda: l_confirm(lang='NE')), ('PatLinkResched', '', l_resched),
    ('PatLinkCancel', '', l_cancel), ('PatLinkExpired', '', l_expired), ('PatLinkPay', '', l_pay), ('PatLinkPaid', '', lambda: l_pay(True)),
    ('PatLinkForm', '', l_form), ('PatLinkConsent', '', l_consent), ('PatLinkSummary', '', l_summary), ('PatLinkStop', '', l_stop),
]

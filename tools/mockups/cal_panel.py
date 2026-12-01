# Calendar step 1 (CMD-216): the four panel actions not drawn on the approved Calendar boards: Discount, Extend, Add treatment, Book again.
# Behaviour follows BookingActionModal.jsx at 16ec3d1 (limits, approver routing, extend variants, block-overlap check, pick-and-place rebook).
# Step-1 tab set: Details · Payment · Discount · History (Messages joins in step 5, between Details and Payment).
from kit import *
from agents import (FD, MG, field, inputbox)
from cal import (cb, day, sheet, kvrow, suman_head, dd, HP, y, T)

TABS = ['Details', 'Payment', 'Discount', 'History']
CALM = 'padding: 12px; border-radius: 10px'


def note(tone, title, text, extra=''):
    bg, bd, ink, ic = {'yellow': ('#fff8e1', '#fae19e', '#4b3900', 'alert'), 'red': ('#fff1ef', '#ffc4be', '#76000c', 'alert'),
                       'gray': ('#f7f7f7', 'var(--line)', 'var(--text)', 'lock'), 'green': ('#eef8ee', '#bce0bb', '#00490b', 'check')}[tone]
    return (f'<div role="{"alert" if tone == "red" else "status"}" style="display: flex; gap: 10px; {CALM}; background: {bg}; border: 1px solid {bd}">'
            f'<span style="flex: 0 0 auto; color: {ink}; margin-top: 1px">{svg(ic, 16, 2.2)}</span><div style="display: flex; flex-direction: column; gap: 4px">'
            f'<span style="font-weight: 600; color: {ink}">{title}</span><span>{text}</span>{extra}</div></div>')


def check(on):
    return (f'<span role="checkbox" aria-checked="{"true" if on else "false"}" style="flex: 0 0 18px; height: 18px; box-sizing: border-box; border-radius: 5px; '
            f'border: 2px solid {"#1b1b1b" if on else "#6a6a6a"}; background: {"#1b1b1b" if on else "transparent"}; color: #fff; display: inline-flex; align-items: center; justify-content: center">'
            f'{svg("check", 12, 3) if on else ""}</span>')


def seg2(items, sel):
    return ('<div role="group" style="display: inline-flex; gap: 2px; padding: 2px; border-radius: 10px; background: var(--neutral)">' +
            ''.join(f'<button type="button" aria-pressed="{"true" if t == sel else "false"}" style="height: 32px; padding: 0 14px; border-radius: 8px; border: 0; font-weight: 500; '
                    f'background: {"var(--card)" if t == sel else "transparent"}; box-shadow: {"0 1px 2px rgba(0,0,0,0.12)" if t == sel else "none"}">{t}</button>' for t in items) + '</div>')


def money_rows(rows):
    out = ''
    for k, v, strong in rows:
        w = 600 if strong else 400
        out += (f'<div style="display: flex; justify-content: space-between; padding: 6px 0; {"border-top: 1px solid var(--line); " if strong else ""}font-weight: {w}">'
                f'<span>{k}</span><span style="font-variant-numeric: tabular-nums">{v}</span></div>')
    return f'<div style="display: flex; flex-direction: column">{out}</div>'


def trow(on, name, when, base, rate, after, override=''):
    ov = override or '<a href="#" style="font-size: 12px">Own rate</a>'
    return (f'<div style="display: grid; grid-template-columns: 18px minmax(0, 1fr) auto; gap: 10px; align-items: start; padding: 10px 0; border-top: 1px solid var(--line)">{check(on)}'
            f'<div style="min-width: 0"><div style="font-weight: 600">{name}</div><div style="font-size: 12px; color: var(--text2)">{when} · NPR {base}</div>'
            f'<div style="margin-top: 6px">{ov}</div></div>'
            f'<div style="text-align: right; font-variant-numeric: tabular-nums"><div style="font-weight: 600">NPR {after}</div><div style="font-size: 12px; color: var(--text2)">{rate}</div></div></div>')


def rate_box(v, unit='%', w='96px'):
    return (f'<div style="display: inline-flex; align-items: center; gap: 6px; width: {w}; height: 32px; box-sizing: border-box; padding: 0 10px; border-radius: 8px; border: 1px solid rgba(0,0,0,0.16)">'
            f'<span style="flex: 1 1 auto; font-variant-numeric: tabular-nums">{v}</span><span style="color: var(--text2)">{unit}</span></div>')


def reason(text):
    col = 'var(--text)' if text else '#6a6a6a'
    return (f'<div style="min-height: 52px; box-sizing: border-box; padding: 10px 12px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16); color: {col}">'
            f'{text or "Why? Shown on the receipt record and in Reports › Discounts"}</div>')


def sub():
    t, s = suman_head()
    return t, s


# ---------------------------------------------------------------- Discount

def discount_form(over=False):
    if over:
        ext_row = trow(True, 'Extraction, upper right wisdom tooth', '12:15 pm', '3,500', '20% · own rate', '2,800',
                       f'<span style="display: inline-flex; align-items: center; gap: 8px">{rate_box("20")}<a href="#" style="font-size: 12px">Use shared rate</a></span>')
        totals = money_rows([('Before discount', 'NPR 5,000', False), ('Discount', '− NPR 850', False), ('To pay', 'NPR 4,150', True)])
    else:
        ext_row = trow(True, 'Extraction, upper right wisdom tooth', '12:15 pm', '3,500', '10%', '3,150')
        totals = money_rows([('Before discount', 'NPR 5,000', False), ('Discount', '− NPR 500', False), ('To pay', 'NPR 4,500', True)])
    rows = (ext_row + trow(True, 'Scaling and polishing', '1:00 pm · Kabita Lama', '1,500', '10%', '1,350')
            + f'<div style="font-size: 12px; color: var(--text2); padding-top: 8px; border-top: 1px solid var(--line)">Other unpaid treatments for Suman today. Untick to leave one out.</div>')
    shared = f'<div style="display: flex; align-items: center; gap: 12px">{seg2(["Percent", "NPR"], "Percent")}{rate_box("10")}<span style="color: var(--text2); font-size: 13px">for every ticked treatment</span></div>'
    body = (field('Discount', shared) + field('Treatments', f'<div>{rows}</div>')
            + field('Reason', reason('Regular patient, 6 visits since 2023')) + totals)
    if over:
        appr = dd('Sabin Rai · Manager')
        body += note('yellow', '20% is above your limit of 15%', 'A manager or admin must approve it. The discount is not applied until they do.',
                     f'<div style="display: flex; align-items: center; gap: 8px; margin-top: 4px"><span style="font-weight: 500">Send to</span>{appr}</div>')
        foot = btn('Send for approval') + btn('Cancel', 'plain')
    else:
        foot = btn('Apply discount') + btn('Cancel', 'plain') + '<span style="flex: 1 1 auto"></span>' + small('You can give up to 15% without approval')
    t, s = sub()
    return sheet(t, s, TABS, 'Discount', body, foot)


def discount_pending():
    body = (note('yellow', 'Waiting for Sabin Rai to approve', '20% on the extraction and 10% on scaling (NPR 850 in all). Sent by you at 12:02 pm. Reason: “Regular patient, 6 visits since 2023”.',
                 small('Until it is approved, the full amount is due.'))
            + money_rows([('Before discount', 'NPR 5,000', False), ('Discount (waiting)', '− NPR 850', False), ('To pay now', 'NPR 5,000', True)]))
    t, s = sub()
    return sheet(t, s, TABS, 'Discount', body, btn('Collect payment', 'neutral') + btn('Close', 'plain'))


def discount_applied():
    def ap(name, rate, amt):
        return (f'<div style="display: flex; align-items: center; gap: 10px; padding: 10px 0; border-top: 1px solid var(--line)"><div style="flex: 1 1 auto"><div style="font-weight: 600">{name}</div>'
                f'<div style="font-size: 12px; color: var(--text2)">{rate} · Regular patient, 6 visits since 2023 · Anita Karki, 12:02 pm</div></div>'
                f'<span style="font-variant-numeric: tabular-nums">− NPR {amt}</span>{btn("Remove", "plain", 28)}</div>')
    body = (note('green', 'Discount applied', 'NPR 500 off across 2 treatments.')
            + '<div>' + ap('Extraction, upper right wisdom tooth', '10%', '350') + ap('Scaling and polishing', '10%', '150') + '</div>'
            + money_rows([('Before discount', 'NPR 5,000', False), ('Discount', '− NPR 500', False), ('To pay', 'NPR 4,500', True)])
            + small('Removing a discount puts the full price back. It is logged in History.'))
    t, s = sub()
    return sheet(t, s, TABS, 'Discount', body, btn('Collect NPR 4,500') + btn('Close', 'plain'))


def discount_locked():
    body = (note('gray', 'Discount is closed for this booking', 'It is fully paid (receipt 2083/84-0412, NPR 3,500, cash). A discount can’t change money already taken.',
                 '<a href="#">Refund from the receipt in Money › Receipts</a>')
            + small('A discount is also closed when the day is closed, or the booking is cancelled or a no-show.'))
    t, s = sub()
    return sheet(t, s, TABS, 'Discount', body, btn('Close', 'neutral'))


# ---------------------------------------------------------------- Extend

def extend_panel():
    def opt(on, mins, end, price, plus):
        return (f'<label style="display: flex; gap: 12px; align-items: center; padding: 12px 14px; border-radius: 12px; border: {"2px solid #1b1b1b" if on else "1px solid var(--line)"}">'
                f'<span style="flex: 0 0 18px; height: 18px; position: relative; border-radius: 9999px; border: 2px solid {"#1b1b1b" if on else "#6a6a6a"}; box-sizing: border-box">'
                f'{"<span style=\"position: absolute; inset: 3px; border-radius: 9999px; background: #1b1b1b\"></span>" if on else ""}</span>'
                f'<span style="flex: 1 1 auto"><span style="display: block; font-weight: 600">{mins} min · ends {end}</span>'
                f'<span style="display: block; font-size: 12px; color: var(--text2)">Extraction, upper right wisdom tooth ({mins} min)</span></span>'
                f'<span style="text-align: right; font-variant-numeric: tabular-nums"><span style="display: block; font-weight: 600">NPR {price}</span><span style="display: block; font-size: 12px; color: var(--text2)">+ NPR {plus}</span></span></label>')
    body = (f'<div style="display: flex; align-items: center; gap: 8px"><a href="#" style="display: inline-flex; align-items: center; gap: 4px; text-decoration: none">{svg("chevl", 16, 2)}Details</a></div>'
            + '<h3 style="margin: 0; font-size: 17px">Make this visit longer</h3>'
            + '<div style="color: var(--text2)">Now 45 min, 12:15–1:00 pm, NPR 3,500. Pick a longer version of the same treatment; the price changes to that version’s price.</div>'
            + opt(True, 60, '1:15 pm', '4,500', '1,000') + opt(False, 90, '1:45 pm', '6,000', '2,500')
            + note('yellow', 'Check the calendar after', 'Extending does not move the next booking, lunch or blocked time. A longer visit can overlap them.')
            + small('Only longer versions set up in Settings › Prices are offered. When there are none, Extend is not in the menu.'))
    foot = btn('Extend to 60 min') + btn('Cancel', 'plain')
    t, s = sub()
    return sheet(t, s, TABS, 'Details', body, foot)


# ---------------------------------------------------------------- Add treatment and Book again (one form, two titles)

def booking_form(mode='add', clash=False, error=False):
    add = mode == 'add'
    sel = lambda v: dd(v).replace('flex: 0 0 auto;', 'width: 100%; justify-content: space-between;')
    who = (f'<div style="display: flex; align-items: center; gap: 10px; {CALM}; border: 1px solid var(--line)">'
           f'<span style="flex: 0 0 32px; height: 32px; border-radius: 9999px; background: #e2e2e2; display: flex; align-items: center; justify-content: center; font-weight: 600; font-size: 12px">SK</span>'
           f'<span style="flex: 1 1 auto"><span style="display: block; font-weight: 600">Suman Khadka</span><span style="display: block; font-size: 12px; color: var(--text2)">+977 984-1234567 · same patient</span></span></div>')
    if add:
        tr, dt, tm, pr, ch = 'Scaling and polishing · 45 min · NPR 1,500', 'Tue 24 Nov (today)', '1:00 pm', 'Kabita Lama', 'Hygiene'
        hint = 'A separate booking, paid on its own. It shows on the calendar as soon as you add it.'
    else:
        tr, dt, tm, pr, ch = 'Extraction, upper right wisdom tooth · 45 min · NPR 3,500', 'Thu 3 Dec', '10:00 am', 'Dr. Ritu Joshi (same as before)', 'Chair 2 (same as before)'
        hint = 'A new booking. This one stays as it is. Payment is collected at the new visit.'
    if clash:
        tm = '1:30 pm'
    body = (field('Patient', who) + field('Treatment', sel(tr)) +
            f'<div style="display: grid; grid-template-columns: 1fr 1fr; gap: 12px">{field("Date", sel(dt))}{field("Time", sel(tm), "Every 15 min, within opening hours")}</div>'
            f'<div style="display: grid; grid-template-columns: 1fr 1fr; gap: 12px">{field("Practitioner", sel(pr))}{field("Chair", sel(ch))}</div>')
    if clash:
        body += note('yellow', 'Kabita Lama is blocked 1:30–2:30 pm', 'Blocked time: Training. Pick another time or another practitioner.')
    if error:
        body += note('red', 'Couldn’t add the treatment', 'Kabita Lama already has a booking at 1:00 pm (Manoj Thapa). Pick another time. Nothing was saved.')
    body += small(hint)
    label = 'Add treatment' if add else 'Book Thu 3 Dec, 10:00 am'
    foot = btn(label, disabled=clash) + btn('Cancel', 'plain')
    title = 'Add a treatment' if add else 'Book again'
    return sheet(title, 'Suman Khadka · from the booking on Tue 24 Nov, 12:15 pm', [], '', body, foot)


# ---------------------------------------------------------------- Book again: pick and place on the calendar

GRID_TOP = 217      # page y of the grid's 9:00 line (same as cal.slot_menu)
COLX = {0: 472, 1: 704, 2: 936}
COLW = 230


def place_layer(fail=False):
    t = 14.0 if fail else 16.0
    col = 0 if fail else 2
    ghost = '' if fail else (f'<div aria-hidden="true" style="position: absolute; left: {COLX[col]}px; top: {GRID_TOP + y(t) + 2}px; width: {COLW}px; height: {int(HP * 0.75) - 4}px; box-sizing: border-box; '
             f'border-radius: 8px; border: 2px dashed #1b1b1b; background: rgba(0,0,0,0.04); padding: 5px 8px; font-size: 12px; font-weight: 600">4:00–4:45 pm</div>')
    cx, cy = COLX[col] + 24, GRID_TOP + y(t) + 24
    float_card = (f'<div aria-hidden="true" style="position: absolute; left: {cx}px; top: {cy}px; width: 220px; padding: 10px 12px; border-radius: 10px; background: var(--card); '
                  f'box-shadow: 0 8px 24px rgba(0,0,0,0.22); opacity: 0.95; z-index: 7"><div style="font-weight: 600">Suman Khadka</div>'
                  f'<div style="font-size: 12px; color: var(--text2)">Extraction, upper right wisdom tooth · 45 min</div></div>')
    bar = (f'<div role="status" style="position: absolute; left: 264px; right: 32px; top: 84px; height: 48px; box-sizing: border-box; display: flex; align-items: center; gap: 12px; padding: 10px 12px 10px 16px; '
           f'border-radius: 12px; background: #1b1b1b; color: #fff; z-index: 8; box-shadow: 0 8px 24px rgba(0,0,0,0.22)">{svg("calendar", 16, 2)}'
           f'<span style="flex: 1 1 auto"><strong>Book again:</strong> Suman Khadka, extraction (45 min). Click a free time on the calendar. Esc opens the form instead.</span>'
           f'<button type="button" style="height: 28px; padding: 0 10px; border-radius: 8px; border: 0; background: rgba(255,255,255,0.16); color: #fff; font-weight: 500">Cancel</button></div>')
    toast = ''
    if fail:
        toast = (f'<div role="alert" style="position: absolute; left: 50%; transform: translateX(-30%); bottom: 24px; display: flex; align-items: center; gap: 10px; padding: 12px 16px; border-radius: 12px; '
                 f'background: #fff1ef; border: 1px solid #ffc4be; color: #76000c; z-index: 8; box-shadow: 0 8px 24px rgba(0,0,0,0.12)">{svg("alert", 16, 2.2)}'
                 f'<span><strong>Couldn’t book 2:00 pm.</strong> Dr. Anil Sharma is not working then. Pick another time; you are still in Book again.</span></div>')
    return bar + ghost + float_card + toast


def placed_layer():
    newc = (f'<div style="position: absolute; left: {COLX[2] + 4}px; top: {GRID_TOP + y(16.0) + 2}px; width: {COLW - 8}px; height: {int(HP * 0.75) - 4}px; box-sizing: border-box; '
            f'padding: 5px 8px; border-radius: 8px; border: 2px solid #1b1b1b; background: #fff; box-shadow: 0 4px 12px rgba(0,0,0,0.16); z-index: 4">'
            f'<div style="font-weight: 600; font-size: 13px">Suman Khadka</div><div style="font-size: 12px; color: var(--text2)">4:00–4:45 pm · Extraction</div>'
            f'<div style="font-size: 11px; font-weight: 600; color: #00490b">Confirmed</div></div>')
    toast = (f'<div role="status" style="position: absolute; left: 50%; transform: translateX(-30%); bottom: 24px; display: flex; align-items: center; gap: 12px; padding: 12px 16px; border-radius: 12px; '
             f'background: #1b1b1b; color: #fff; z-index: 8; box-shadow: 0 8px 24px rgba(0,0,0,0.22)">{svg("check", 16, 2.4)}'
             f'<span>Booked again: today 4:00 pm with Dr. Bishal Karki. Payment is collected at that visit.</span>'
             f'<a href="#" style="color: #fff; font-weight: 600">Open</a></div>')
    return newc + toast


# ---------------------------------------------------------------- boards

S = 'P3 · step 1 · new'
SEL = (1, 12.25)


def b(title, cover, role=FD):
    return cb(f'{T} · {title} · {S}', role, day(role=role, sel=SEL), cover=cover)


BOARDS = [
    ('CalPanelDiscount', '', lambda: b('Discount (within your limit)', discount_form())),
    ('CalPanelDiscountApproval', '', lambda: b('Discount (over your limit: send for approval)', discount_form(over=True))),
    ('CalPanelDiscountWaiting', '', lambda: b('Discount (waiting for approval)', discount_pending())),
    ('CalPanelDiscountApplied', '', lambda: b('Discount (applied)', discount_applied())),
    ('CalPanelDiscountClosed', '', lambda: b('Discount (closed: fully paid)', discount_locked())),
    ('CalPanelExtend', '', lambda: b('Extend (longer version)', extend_panel())),
    ('CalPanelAddTreatment', '', lambda: b('Add a treatment', booking_form('add'))),
    ('CalPanelAddTreatmentBlocked', '', lambda: b('Add a treatment (time is blocked)', booking_form('add', clash=True))),
    ('CalPanelAddTreatmentError', '', lambda: b('Add a treatment (save failed)', booking_form('add', error=True))),
    ('CalBookAgainPlace', '', lambda: cb(f'{T} · Book again (pick a time on the calendar) · {S}', FD, day(), cover=place_layer())),
    ('CalBookAgainFailed', '', lambda: cb(f'{T} · Book again (slot taken) · {S}', FD, day(), cover=place_layer(fail=True))),
    ('CalBookAgainDone', '', lambda: cb(f'{T} · Book again (booked) · {S}', FD, day(), cover=placed_layer())),
    ('CalBookAgainForm', '', lambda: b('Book again (form: Esc, or from the Bookings list)', booking_form('again'))),
]

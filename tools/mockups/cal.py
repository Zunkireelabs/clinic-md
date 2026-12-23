# Calendar (Phase 3, port step 1 + booking panel), redesigned on DESIGN-DIRECTION. Reference: bookX stage fddeaf6 (captured 2026-11-22).
# Improvements over bookX/today: a "Needs attention" strip (unassigned, not confirmed, running late) instead of a permanent orange column;
# running-late with an agent-drafted notice; agent marks on cards; slot suggestions in New booking; booking panel with Messages and History;
# a one-practitioner Week; Month shows how full each day is; phone opens as an agenda.
from kit import *
from agents import (FD, PR, MG, OW, RO, page, box, side_card, kv2, centre, dialog, field, inputbox, radio, switch)

ICON.update({'chevl': 'M15 6l-6 6 6 6', 'chevr': 'M9 6l6 6-6 6', 'plus': 'M12 5v14M5 12h14', 'clock': 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 7v5l3 2',
             'chair': 'M6 4v8h10M6 12v8M16 12v8M6 16h10', 'heart': 'M12 20s-7-4.5-7-10a4 4 0 0 1 7-2.6A4 4 0 0 1 19 10c0 5.5-7 10-7 10z',
             'msg': 'M4 5h16v11H8l-4 4z', 'history': 'M3 12a9 9 0 1 0 3-6.7M3 4v5h5M12 8v4l3 2', 'zoomin': 'M11 18a7 7 0 1 0 0-14 7 7 0 0 0 0 14zM20 20l-4-4M8 11h6M11 8v6',
             'list': 'M8 6h12M8 12h12M8 18h12M4 6h.01M4 12h.01M4 18h.01', 'cols': 'M4 5h4v14H4zM10 5h4v14h-4zM16 5h4v14h-4z', 'eyeoff': 'M3 3l18 18M10.6 10.6a2 2 0 0 0 2.8 2.8M9.9 5.1A9.7 9.7 0 0 1 12 5c6.4 0 10 7 10 7a17 17 0 0 1-3.2 4.1M6.6 6.6A17 17 0 0 0 2 12s3.6 7 10 7a9.6 9.6 0 0 0 5.4-1.6'})

DAY = 'Tuesday 24 November'
H0, H1, HP = 9, 18, 88          # 9:00 to 6:00 pm, 88 px per hour (zoom: normal)
NOW = 11 + 20 / 60              # 11:20 am

PRACS = [  # initials, name, chair, hours, header note
    ('AS', 'Dr. Anil Sharma', 'Chair 1', '9:00–1:00', ''),
    ('RJ', 'Dr. Ritu Joshi', 'Chair 2', '10:00–6:00', 'late'),
    ('BK', 'Dr. Bishal Karki', 'Chair 3', '9:00–6:00', ''),
    ('KL', 'Kabita Lama', 'Hygiene', '9:00–5:00', ''),
]

# col, start, end, name, treatment, status, extra-flags
BOOK = [
    (0, 9.0, 9.5, 'Sunita Maharjan', 'Scaling', 'done', ''),
    (0, 9.5, 10.5, 'Rajan Shakya', 'Root canal, visit 2', 'done', 'agent'),
    (0, 11.5, 12.0, 'Nisha Pradhan', 'Braces adjustment', 'confirmed', 'agent'),
    (0, 12.25, 13.0, 'Kabita Bista', 'Crown preparation', 'notconfirmed', 'alert:Latex'),
    (1, 10.0, 10.75, 'Asha Tamang', 'New patient consultation', 'done', 'new'),
    (1, 10.75, 11.25, 'Kiran Basnet', 'Filling, lower right', 'inchair', 'over'),
    (1, 12.25, 13.0, 'Suman Khadka', 'Extraction, wisdom tooth', 'confirmed', 'alert:Penicillin agent'),
    (1, 13.5, 14.5, 'Bimala Gurung', 'Crown fitting', 'confirmed', 'agent'),
    (1, 14.5, 15.0, 'Rohit Shrestha', 'Scaling', 'confirmed', 'agent'),
    (1, 15.25, 16.25, 'Sabina Magar', 'Root canal, visit 1', 'confirmed', 'alert:Diabetic agent'),
    (1, 16.5, 17.0, 'Dinesh Karki', 'Check-up', 'notconfirmed', ''),
    (2, 9.0, 10.0, 'Hari Prasad Koirala', 'Filling, upper left', 'done', ''),
    (2, 10.25, 11.25, 'Gita Adhikari', 'Review, root canal', 'arrived', 'agent'),
    (2, 11.5, 12.5, 'Ram Bahadur Thapa', 'Extraction', 'confirmed', 'agent'),
    (2, 14.0, 15.0, 'Prakash Joshi', 'Implant consultation', 'confirmed', 'new'),
    (2, 15.5, 16.0, 'Bishnu Rai', 'Check-up', 'noshowrisk', ''),
    (3, 9.0, 9.75, 'Maya Shrestha', 'Scaling and polishing', 'done', ''),
    (3, 10.0, 10.75, 'Rohini KC', 'Scaling and polishing', 'done', 'agent'),
    (3, 11.0, 11.75, 'Sarita Lama', 'Scaling and polishing', 'inchair', ''),
    (3, 13.0, 13.75, 'Manoj Thapa', 'Fluoride, child', 'confirmed', 'agent'),
    (3, 14.0, 14.75, 'Nirmala KC', 'Scaling and polishing', 'confirmed', 'agent'),
]

STATUS = {  # label, chip tone, card background, faded
    'done': ('Done', 'gray', '#ffffff', True),
    'confirmed': ('Confirmed', 'green', '#ffffff', False),
    'notconfirmed': ('Not confirmed', 'yellow', '#ffffff', False),
    'arrived': ('Arrived', 'gray', '#ffffff', False),
    'inchair': ('In chair', 'gray', '#ffffff', False),
    'noshowrisk': ('No reply', 'yellow', '#ffffff', False),
}


def t12(h):
    hh, mm = int(h), int(round((h - int(h)) * 60))
    ap = 'am' if hh < 12 else 'pm'
    h2 = hh if hh <= 12 else hh - 12
    return f'{h2}:{mm:02d}' + (f' {ap}' if False else '')


def ampm(h):
    hh = int(h)
    return f'{t12(h)} {"am" if hh < 12 else "pm"}'


def y(h):
    return int((h - H0) * HP)


def card(b, sel=False, hover=False):
    col, s, e, name, tr, st, fl = b
    label, tone, bg, faded = STATUS[st]
    h = y(e) - y(s) - 4
    agent = 'agent' in fl
    over = 'over' in fl
    alert = ''
    if 'alert:' in fl:
        a = fl.split('alert:')[1].split()[0]
        alert = f'<span title="Alert: {a}" style="display: inline-flex; align-items: center; height: 18px; padding: 0 6px; border-radius: 9999px; background: #ffc4be; color: #76000c; font-size: 11px; font-weight: 600">{a}</span>'
    new = '<span style="display: inline-flex; align-items: center; height: 18px; padding: 0 6px; border-radius: 9999px; background: #e2e2e2; font-size: 11px; font-weight: 600">New</span>' if 'new' in fl else ''
    am = (f'<span aria-label="Confirmed by the Follow-up agent" style="display: inline-flex; align-items: center; justify-content: center; width: 18px; height: 18px; border-radius: 9999px; background: var(--agent-muted); color: var(--on-agent-muted)">{svg("spark", 11, 2.2)}</span>'
          if agent and st in ('confirmed', 'done', 'arrived') else '')
    stat = f'<span style="display: inline-flex; align-items: center; gap: 4px; font-size: 11px; font-weight: 600; color: {"#00490b" if tone == "green" else "#4b3900" if tone == "yellow" else "var(--text2)"}">{label}</span>'
    if st == 'inchair':
        stat = f'<span style="font-size: 11px; font-weight: 600">In chair{" · 10 min over" if over else ""}</span>'
    border = '2px solid #1b1b1b' if sel else ('1px solid #8a5a00' if over else '1px solid rgba(0,0,0,0.14)')
    shadow = 'box-shadow: 0 4px 12px rgba(0,0,0,0.16); ' if hover or sel else ''
    tm = f'<span style="font-size: 11px; color: var(--text2); font-variant-numeric: tabular-nums; white-space: nowrap">{t12(s)}–{ampm(e)}</span>'
    nm = f'<span style="flex: 1 1 auto; min-width: 0; font-weight: 600; font-size: 13px; line-height: 1.3; white-space: nowrap; overflow: hidden; text-overflow: ellipsis">{name}</span>'
    if h < 50:
        lines = [f'<div style="display: flex; align-items: center; gap: 6px">{nm}{am}{tm}</div>']
        if alert or new:
            lines.append(f'<div style="display: flex; gap: 4px">{alert}{new}</div>')
    else:
        lines = [f'<div style="display: flex; align-items: center; gap: 6px">{nm}{am}</div>',
                 f'<div style="font-size: 12px; color: var(--text2); line-height: 1.3; white-space: nowrap; overflow: hidden; text-overflow: ellipsis">{t12(s)}–{ampm(e)} · {tr}</div>',
                 f'<div style="display: flex; align-items: center; gap: 4px; flex-wrap: wrap; margin-top: 2px">{stat}{alert}{new}</div>']
    if over:
        ext = (f'<div aria-hidden="true" style="position: absolute; left: -1px; right: -1px; top: {h}px; height: {y(NOW) - y(e) + 4}px; border: 1px dashed #8a5a00; border-top: 0; border-radius: 0 0 8px 8px; '
               f'background: repeating-linear-gradient(135deg, rgba(138,90,0,0.10) 0 6px, transparent 6px 12px)"></div>')
    else:
        ext = ''
    op = 'opacity: 0.55; ' if faded else ''
    return (f'<button type="button" style="{op}{shadow}position: absolute; left: 4px; right: 4px; top: {y(s) + 2}px; height: {h}px; box-sizing: border-box; padding: 5px 8px; border-radius: 8px; '
            f'border: {border}; background: {bg}; text-align: left; overflow: visible; display: flex; flex-direction: column; gap: 1px; font: inherit; color: var(--text)">{"".join(lines)}{ext}</button>')


def col_head(p, i, late=False, compact=False):
    ini, name, chair, hours, note = p
    lt = chip('Running 20 min late', 'yellow') if late and note == 'late' else f'<span style="color: var(--text2); font-size: 12px">{chair} · {hours}</span>'
    return (f'<div style="flex: 1 1 0; min-width: 0; display: flex; align-items: center; gap: 8px; padding: 8px 10px; border-left: 1px solid var(--line)">'
            f'<span style="flex: 0 0 28px; height: 28px; border-radius: 9999px; background: #e2e2e2; display: flex; align-items: center; justify-content: center; font-weight: 600; font-size: 11px">{ini}</span>'
            f'<span style="min-width: 0; display: flex; flex-direction: column"><span style="font-weight: 600; font-size: 13px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis">{name}</span>{lt}</span></div>')


def grid(books, pracs=PRACS, sel=None, hover=None, late=True, now=True, unassigned=True, height=None, off_cols=(), only=None):
    hrs = ''.join(f'<div style="position: absolute; top: {y(h) - 7}px; right: 8px; font-size: 11px; color: var(--text2); font-variant-numeric: tabular-nums">{ampm(h).replace(":00", "")}</div>' for h in range(H0 + 1, H1))
    lines = ''.join(f'<div style="position: absolute; left: 0; right: 0; top: {y(h)}px; border-top: 1px solid var(--line)"></div>' for h in range(H0, H1))
    halves = ''.join(f'<div style="position: absolute; left: 0; right: 0; top: {y(h + 0.5)}px; border-top: 1px dashed rgba(0,0,0,0.05)"></div>' for h in range(H0, H1))
    gh = (H1 - H0) * HP
    cols = ''
    heads = ''
    if unassigned:
        heads += (f'<div style="flex: 0 0 132px; display: flex; flex-direction: column; justify-content: center; padding: 8px 10px; border-left: 1px solid var(--line)">'
                  f'<span style="font-weight: 600; font-size: 13px">Unassigned</span><span style="color: var(--text2); font-size: 12px">1 online booking</span></div>')
        ub = (f'<button type="button" style="position: absolute; left: 4px; right: 4px; top: {y(13.0) + 2}px; height: {HP // 2 * 2 - 4}px; box-sizing: border-box; padding: 5px 8px; border-radius: 8px; border: 1px dashed #4b3900; background: #fff8e1; text-align: left; font: inherit; display: flex; flex-direction: column; gap: 1px">'
              f'<span style="font-size: 11px; color: var(--text2)">1:00–2:00 pm</span><span style="font-weight: 600; font-size: 13px">Pooja Rana</span><span style="font-size: 12px; color: var(--text2)">Whitening</span>'
              f'<span style="font-size: 11px; font-weight: 600; color: #4b3900">Booked online · assign</span></button>')
        cols += f'<div style="flex: 0 0 132px; position: relative; border-left: 1px solid var(--line); background: repeating-linear-gradient(180deg, transparent 0 {HP}px)">{ub}</div>'
    for i, p in enumerate(pracs):
        if only is not None and i != only:
            continue
        heads += col_head(p, i, late)
        bs = ''.join(card(bk, sel == (bk[0], bk[1]), hover == (bk[0], bk[1])) for bk in books if bk[0] == i)
        shade = ''
        if p[1] == 'Dr. Anil Sharma':
            shade = f'<div style="position: absolute; left: 0; right: 0; top: {y(13)}px; bottom: 0; background: repeating-linear-gradient(135deg, rgba(0,0,0,0.04) 0 6px, transparent 6px 12px)"><span style="position: absolute; top: 8px; left: 8px; font-size: 11px; color: var(--text2)">Not working after 1:00 pm</span></div>'
        if p[1] == 'Dr. Ritu Joshi':
            shade = f'<div style="position: absolute; left: 0; right: 0; top: 0; height: {y(10)}px; background: repeating-linear-gradient(135deg, rgba(0,0,0,0.04) 0 6px, transparent 6px 12px)"></div>'
        lunch = f'<div style="position: absolute; left: 4px; right: 4px; top: {y(13.0) + 2}px; height: {HP // 2 - 4}px; border-radius: 8px; background: var(--neutral); display: flex; align-items: center; padding: 0 8px; font-size: 11px; color: var(--text2)">Lunch</div>' if p[1] in ('Dr. Ritu Joshi', 'Dr. Bishal Karki') else ''
        cols += f'<div style="flex: 1 1 0; min-width: 0; position: relative; border-left: 1px solid var(--line)">{shade}{lunch}{bs}</div>'
    nl = (f'<div aria-label="Now, 11:20 am" style="position: absolute; left: 56px; right: 0; top: {y(NOW)}px; border-top: 2px solid #1b1b1b; z-index: 2">'
          f'<span style="position: absolute; left: -48px; top: -10px; height: 18px; padding: 0 5px; border-radius: 9999px; background: #1b1b1b; color: #ffffff; font-size: 11px; font-weight: 600; line-height: 18px">11:20</span></div>') if now else ''
    hh = height or gh
    return (f'<div style="border-radius: 12px; border: 1px solid var(--line); background: var(--card); overflow: hidden; display: flex; flex-direction: column">'
            f'<div style="display: flex; border-bottom: 1px solid var(--line); background: var(--card)"><div style="flex: 0 0 56px"></div>{heads}</div>'
            f'<div style="position: relative; height: {hh}px; overflow: hidden"><div style="position: absolute; inset: 0 0 auto 0; height: {gh}px; display: flex">'
            f'<div style="flex: 0 0 56px; position: relative">{hrs}</div><div style="position: absolute; left: 56px; right: 0; top: 0; height: {gh}px">{lines}{halves}</div>{cols}{nl}</div></div></div>')


# ---------------------------------------------------------------- toolbar, attention strip, frame

def seg(items, sel):
    out = ''.join(f'<button type="button" aria-pressed="{"true" if t == sel else "false"}" style="height: 32px; padding: 0 12px; border-radius: 8px; border: 0; font-weight: 500; '
                  f'background: {"var(--card)" if t == sel else "transparent"}; box-shadow: {"0 1px 2px rgba(0,0,0,0.12)" if t == sel else "none"}; color: {"var(--text)" if t == sel else "var(--text2)"}">{t}</button>' for t in items)
    return f'<div role="group" aria-label="View" style="display: flex; gap: 2px; padding: 2px; border-radius: 10px; background: var(--neutral)">{out}</div>'


def dd(label, icon=None):
    ic = svg(icon, 16, 1.8) if icon else ''
    return (f'<button type="button" style="flex: 0 0 auto; display: inline-flex; align-items: center; gap: 6px; height: 36px; padding: 0 12px; border-radius: 10px; '
            f'border: 1px solid rgba(0,0,0,0.16); background: var(--card); font-weight: 500; white-space: nowrap">{ic}{label}{svg("down", 14, 2)}</button>')


def toolbar(view='Day', date=DAY, by='By practitioner', role=FD):
    nb = btn('New booking', 'primary', 36, 'plus') if role != RO else chip('View only')
    return (f'<div style="display: flex; align-items: center; gap: 8px; flex-wrap: wrap">'
            f'{btn("Today", "neutral", 36)}{iconbtn("chevl", "Previous day", 36)}{iconbtn("chevr", "Next day", 36)}'
            f'<button type="button" style="display: inline-flex; align-items: center; gap: 6px; height: 36px; padding: 0 8px; border: 0; background: transparent; font-size: 17px; font-weight: 600">{date}{svg("down", 16, 2)}</button>'
            f'<span style="flex: 1 1 auto"></span>{dd(by)}{dd("All practitioners", "filter")}{seg(["Day", "4 days", "Week", "Month"], view)}'
            f'{iconbtn("more", "Calendar options", 36)}{nb}</div>')


def attn_item(icon, tone, text, action, agent=False):
    bg, ink = {'yellow': ('#fae19e', '#4b3900'), 'red': ('#ffc4be', '#76000c'), 'gray': ('#e2e2e2', '#1b1b1b')}[tone]
    a = (f'<button type="button" style="flex: 0 0 auto; display: inline-flex; align-items: center; gap: 4px; height: 28px; padding: 0 10px; border-radius: 8px; border: 0; '
         f'background: {"var(--agent-muted)" if agent else "var(--neutral)"}; color: {"var(--on-agent-muted)" if agent else "var(--text)"}; font-size: 12px; font-weight: 600">{svg("spark", 12, 2) if agent else ""}{action}</button>')
    return (f'<div style="flex: 1 1 0; min-width: 0; display: flex; align-items: center; gap: 10px; padding: 8px 10px; border-radius: 10px; background: var(--card); border: 1px solid var(--line)">'
            f'<span style="flex: 0 0 24px; height: 24px; border-radius: 9999px; background: {bg}; color: {ink}; display: flex; align-items: center; justify-content: center">{svg(icon, 13, 2.2)}</span>'
            f'<span style="flex: 1 1 auto; min-width: 0; font-size: 13px; line-height: 1.3">{text}</span>{a}</div>')


def attention(state='normal'):
    if state == 'clear':
        return (f'<div role="status" style="display: flex; align-items: center; gap: 8px; padding: 8px 12px; border-radius: 10px; background: var(--card); border: 1px solid var(--line); font-size: 13px; color: var(--text2)">'
                f'<span style="width: 20px; height: 20px; border-radius: 9999px; background: #bce0bb; color: #00490b; display: flex; align-items: center; justify-content: center">{svg("check", 12, 2.4)}</span>Nothing needs attention on the calendar today.</div>')
    items = [attn_item('clock', 'yellow', '<strong>Dr. Joshi is running 20 min late.</strong> 2 patients are next.', 'Tell them', agent=True),
             attn_item('user', 'yellow', '<strong>1 online booking</strong> has no practitioner yet: Pooja Rana, 1:00 pm.', 'Assign'),
             attn_item('phone', 'yellow', '<strong>2 not confirmed</strong> for today. The agent asked twice; call them.', 'See who')]
    lbl = '<span style="flex: 0 0 auto; font-size: 13px; font-weight: 600">Needs attention</span>'
    return f'<div role="region" aria-label="Needs attention" style="display: flex; align-items: center; gap: 8px">{lbl}{"".join(items)}</div>'


def legend():
    return (f'<div style="display: flex; align-items: center; gap: 14px; flex-wrap: wrap; font-size: 12px; color: var(--text2)">'
            f'<span style="display: inline-flex; align-items: center; gap: 6px"><span style="width: 16px; height: 16px; border-radius: 9999px; background: var(--agent-muted); color: var(--on-agent-muted); display: inline-flex; align-items: center; justify-content: center">{svg("spark", 10, 2.2)}</span>Confirmed or booked by an agent</span>'
            f'<span>{chip("Penicillin", "red")} Alert on the patient’s record</span><span>{chip("New")} First visit</span>'
            f'<span style="display: inline-flex; align-items: center; gap: 6px"><span style="width: 16px; height: 10px; border: 1px dashed #8a5a00; background: repeating-linear-gradient(135deg, rgba(138,90,0,0.10) 0 3px, transparent 3px 6px)"></span>Running over</span>'
            f'<span style="margin-left: auto">Faded = done · Press N for a new booking, T for today</span></div>')


def cb(title, role, inner, top='', cover='', h=1000, badge=None):
    n = {FD: 6, PR: 1, MG: 6, OW: 9, RO: 0}[role] if badge is None else badge
    return board(title, role, n, page(inner, top), cover=cover, active='Calendar', h=h)


def day(role=FD, sel=None, hover=None, cover='', state='normal', top=''):
    inner = toolbar(role=role) + attention('normal' if state == 'normal' else 'clear') + grid(BOOK, sel=sel, hover=hover) + legend()
    return inner


# ---------------------------------------------------------------- boards: front desk

T = 'Calendar · Front desk'


def fd_day():
    return cb(f'{T} · Day (normal) · P3 · changes', FD, day())


def hovercard():
    # Suman Khadka 12:15, Dr. Joshi column (col index 1 => x offset)
    left, top = 940 - 232, 470
    hc = (f'<div role="tooltip" style="position: absolute; left: {left + 232}px; top: {top}px; width: 320px; box-sizing: border-box; padding: 14px; border-radius: 12px; background: var(--card); '
          f'box-shadow: 0 8px 24px rgba(0,0,0,0.18); display: flex; flex-direction: column; gap: 8px; z-index: 5">'
          f'<div style="display: flex; align-items: center; gap: 8px"><span style="font-weight: 600; font-size: 15px; flex: 1 1 auto">Suman Khadka</span>{chip("Confirmed", "green")}</div>'
          f'<div>12:15–1:00 pm · Extraction, upper right wisdom tooth</div><div style="color: var(--text2)">Dr. Ritu Joshi · Chair 2</div>'
          f'<div style="display: flex; gap: 6px; flex-wrap: wrap">{chip("Allergy: penicillin", "red")}{chip("Blood thinners: no")}</div>'
          f'<div style="display: flex; align-items: center; gap: 6px; font-size: 13px">{chip("Follow-up agent", "agent")}<span style="color: var(--text2)">Confirmed by SMS reply yesterday, 6:12 pm</span></div>'
          f'<div style="display: flex; justify-content: space-between; padding-top: 8px; border-top: 1px solid var(--line); font-size: 13px"><span>NPR 3,500 · not paid</span><a href="#">Open chart</a></div>'
          f'<div style="font-size: 12px; color: var(--text2)">BK-20261124-0031 · Drag to move · Click for details</div></div>')
    return hc


def fd_hover():
    inner = day(hover=(1, 12.25))
    return cb(f'{T} · Hover card · P3 · changes', FD, inner, cover=hovercard())


def sheet(title, sub, tabs, sel, body, foot, width=480):
    t = ''.join(f'<a href="#"{" aria-current=\"page\"" if x == sel else ""} style="height: 40px; display: inline-flex; align-items: center; gap: 6px; text-decoration: none; font-weight: {600 if x == sel else 500}; '
                f'color: {"var(--text)" if x == sel else "var(--text2)"}; border-bottom: 2px solid {"#1b1b1b" if x == sel else "transparent"}">{x}</a>' for x in tabs) if tabs else ''
    tb = f'<nav aria-label="Booking sections" style="display: flex; gap: 20px; padding: 0 24px; border-bottom: 1px solid var(--line)">{t}</nav>' if tabs else ''
    return (f'<div style="position: absolute; top: 0; right: 0; bottom: 0; width: {width}px; box-sizing: border-box; background: var(--card); border-left: 1px solid var(--line); '
            f'box-shadow: -8px 0 32px rgba(0,0,0,0.14); display: flex; flex-direction: column; z-index: 6" role="dialog" aria-modal="false" aria-labelledby="bk">'
            f'<div style="display: flex; align-items: flex-start; gap: 8px; padding: 20px 24px 12px"><div style="flex: 1 1 auto; min-width: 0"><h2 id="bk" style="margin: 0; font-size: 20px; font-weight: 600">{title}</h2>'
            f'<div style="color: var(--text2); margin-top: 2px">{sub}</div></div>{iconbtn("x", "Close")}</div>{tb}'
            f'<div style="flex: 1 1 auto; overflow: hidden; padding: 16px 24px; display: flex; flex-direction: column; gap: 16px">{body}</div>'
            f'<div style="display: flex; align-items: center; gap: 8px; padding: 14px 24px; border-top: 1px solid var(--line)">{foot}</div></div>')


def kvrow(k, v):
    return f'<div style="display: grid; grid-template-columns: 120px minmax(0, 1fr); gap: 12px; padding: 8px 0; border-top: 1px solid var(--line)"><span style="color: var(--text2)">{k}</span><span>{v}</span></div>'


BTABS = ['Details', 'Messages', 'Payment', 'History']


def suman_head():
    return ('Suman Khadka', 'Tue 24 Nov · 12:15–1:00 pm · Dr. Ritu Joshi · Chair 2')


def panel_details():
    body = (f'<div style="display: flex; gap: 6px; flex-wrap: wrap">{chip("Confirmed", "green")}{chip("Confirmed by the Follow-up agent", "agent")}</div>'
            f'<div style="display: flex; flex-direction: column; gap: 8px; padding: 12px; border-radius: 10px; background: #fff1ef; border: 1px solid #ffc4be">'
            f'<div style="display: flex; align-items: center; gap: 8px; font-weight: 600; color: #76000c">{svg("alert", 16, 2.4)}Alerts from the chart</div>'
            f'<div>Allergy: penicillin · Last BP 150/95 on 12 Oct</div></div>'
            + '<div>' + kvrow('Treatment', 'Extraction, upper right wisdom tooth (18) · 45 min') + kvrow('Practitioner', 'Dr. Ritu Joshi · <a href="#">change</a>')
            + kvrow('Chair', 'Chair 2') + kvrow('Patient', '<a href="#">Suman Khadka</a> · 41 · +977 984-1234567 · 6 visits since 2023')
            + kvrow('Before the visit', f'{chip("Scribe", "agent")} Pre-visit summary ready: X-ray from 3 Nov, partly erupted, no infection noted.')
            + kvrow('Note', '“Nervous about injections.” Added by Anita Karki') + kvrow('Booking', 'BK-20261124-0031 · booked by phone, 10 Nov, by Anita Karki') + '</div>')
    foot = btn('Check in', 'primary') + btn('Reschedule', 'neutral') + btn('Open chart', 'neutral') + '<span style="flex: 1 1 auto"></span>' + iconbtn('more', 'More: cancel, no-show, add treatment')
    t, s = suman_head()
    return sheet(t, s, BTABS, 'Details', body, foot)


def fd_panel():
    return cb(f'{T} · Booking panel (details) · P3 · changes', FD, day(sel=(1, 12.25)), cover=panel_details())


def panel_messages():
    def bin_(t, m):
        return f'<div style="align-self: flex-start; max-width: 85%; display: flex; flex-direction: column; gap: 3px"><div style="padding: 9px 12px; border-radius: 12px 12px 12px 4px; background: #f1f1f1">{t}</div><span style="font-size: 12px; color: var(--text2)">{m}</span></div>'

    def bout(t, m):
        return (f'<div style="align-self: flex-end; max-width: 85%; display: flex; flex-direction: column; align-items: flex-end; gap: 3px"><div style="padding: 9px 12px; border-radius: 12px 12px 4px 12px; background: var(--agent-muted)">{t}</div>'
                f'<span style="display: flex; gap: 6px; align-items: center; font-size: 12px; color: var(--text2)">{chip("Follow-up agent", "agent")}{m}</span></div>')
    body = (f'<div style="color: var(--text2); font-size: 13px">Messages about this booking, from the patient’s SMS thread. <a href="#">Open in Inbox</a></div>'
            + bout('Hi Suman, your extraction at Bright Smile Lalitpur is on Tue 24 Nov at 12:15 pm. Reply YES to confirm, or call 01-5550123 to change it.', '10 Nov, 4:02 pm · Delivered')
            + bout('Reminder: your extraction is tomorrow at 12:15 pm with Dr. Joshi. Please eat a light meal before you come. Reply YES to confirm.', 'Yesterday, 9:00 am · Approved by Anita Karki')
            + bin_('YES. Can I drive home after?', 'Yesterday, 6:12 pm')
            + f'<div style="align-self: center; display: flex; align-items: center; gap: 6px; padding: 4px 10px; border-radius: 9999px; background: var(--agent-muted); color: var(--on-agent-muted); font-size: 12px">{svg("spark", 12, 2)}Marked confirmed · question handed to front desk</div>'
            + bout('Thank you, you are confirmed. Dr. Joshi’s team will answer your question about driving today.', 'Yesterday, 6:13 pm')
            + f'<div role="textbox" style="min-height: 64px; box-sizing: border-box; padding: 10px 12px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16); color: #6a6a6a">Reply to Suman on SMS</div>')
    foot = btn('Send', 'primary') + btn('Template', 'neutral', 36, 'template') + '<span style="flex: 1 1 auto"></span>' + small('Sent as Anita Karki · SMS')
    t, s = suman_head()
    return sheet(t, s, BTABS, 'Messages', body, foot)


def fd_messages():
    return cb(f'{T} · Booking panel (messages) · P3 · changes', FD, day(sel=(1, 12.25)), cover=panel_messages())


def panel_history():
    def ev(t, who, what, undo=False, agent=False):
        w = chip(who, 'agent') if agent else f'<span style="font-weight: 500">{who}</span>'
        u = '<a href="#" style="font-weight: 500">Undo</a>' if undo else ''
        return (f'<div style="display: flex; gap: 12px; padding: 10px 0; border-top: 1px solid var(--line)"><span style="flex: 0 0 96px; color: var(--text2); font-size: 13px">{t}</span>'
                f'<span style="flex: 1 1 auto; display: flex; flex-direction: column; gap: 4px"><span>{w}</span><span>{what}</span></span>{u}</div>')
    body = ('<div>' + ev('Yesterday 6:12 pm', 'Follow-up agent', 'Marked confirmed (reply “YES”) and handed the driving question to front desk.', True, True)
            + ev('Yesterday 9:00 am', 'Follow-up agent', 'Sent the day-before reminder · approved by Anita Karki', agent=True)
            + ev('12 Nov 2:40 pm', 'Anita Karki', 'Moved from 11:30 am to 12:15 pm (patient asked)', True)
            + ev('10 Nov 4:02 pm', 'Follow-up agent', 'Sent the booking confirmation', agent=True)
            + ev('10 Nov 4:01 pm', 'Anita Karki', 'Booked by phone') + '</div>' + small('Everything here is also in Settings › Audit log.'))
    t, s = suman_head()
    return sheet(t, s, BTABS, 'History', body, btn('Close', 'neutral'))


def fd_history():
    return cb(f'{T} · Booking panel (history) · P3 · changes', FD, day(sel=(1, 12.25)), cover=panel_history())


def slot(t, who, note, on=False):
    return (f'<button type="button" aria-pressed="{"true" if on else "false"}" style="display: flex; flex-direction: column; align-items: flex-start; gap: 2px; padding: 10px 12px; border-radius: 10px; '
            f'border: {"2px solid #1b1b1b" if on else "1px solid var(--line)"}; background: var(--card); font: inherit; text-align: left"><span style="font-weight: 600">{t}</span>'
            f'<span style="font-size: 12px; color: var(--text2)">{who}</span><span style="font-size: 12px; color: var(--text2)">{note}</span></button>')


def panel_new():
    pat = (f'<div style="display: flex; align-items: center; gap: 10px; padding: 10px 12px; border-radius: 10px; border: 1px solid var(--line)">'
           f'<span style="flex: 0 0 32px; height: 32px; border-radius: 9999px; background: #e2e2e2; display: flex; align-items: center; justify-content: center; font-weight: 600; font-size: 12px">BG</span>'
           f'<span style="flex: 1 1 auto"><span style="display: block; font-weight: 600">Bimala Gurung</span><span style="display: block; font-size: 12px; color: var(--text2)">+977 980-5551234 · last visit 21 Nov, crown fitting</span></span>'
           f'<a href="#" style="font-size: 13px">Change</a></div>'
           f'<div style="display: flex; gap: 6px; flex-wrap: wrap">{chip("Agreed to SMS", "green")}{chip("Diabetic", "red")}{chip("NPR 2,000 due", "yellow")}</div>')
    slots = (f'<div style="display: grid; grid-template-columns: 1fr 1fr; gap: 8px">'
             + slot('Today 4:00 pm', 'Dr. Bishal Karki · Chair 3', 'Soonest · fits 45 min')
             + slot('Wed 25 Nov 10:00 am', 'Dr. Ritu Joshi · Chair 2', 'Her usual practitioner', True)
             + slot('Wed 25 Nov 2:15 pm', 'Dr. Bishal Karki · Chair 3', 'First free afternoon')
             + slot('Thu 26 Nov 9:00 am', 'Dr. Ritu Joshi · Chair 2', 'Morning, as she prefers') + '</div>'
             + '<a href="#" style="font-size: 13px">Pick a time on the calendar instead</a>')
    body = (field('Patient', pat) + field('Treatment', inputbox('Crown review · 45 min') + '')
            + field('Practitioner', dd('Any, prefer Dr. Ritu Joshi'))
            + field('Suggested times', slots, 'Checks practitioner hours, chairs, lunch and the treatment’s length.')
            + field('Note', '<div style="min-height: 52px; box-sizing: border-box; padding: 10px 12px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16); color: #6a6a6a">Optional</div>')
            + f'<label style="display: flex; gap: 10px; align-items: center">{switch(True, "Send a confirmation")}<span>Send a booking confirmation by SMS {chip("Follow-up agent", "agent")}</span></label>')
    foot = btn('Book Wed 25 Nov, 10:00 am') + btn('Cancel', 'plain')
    return sheet('New booking', 'Lalitpur branch', [], '', body, foot, width=520)


def fd_new():
    return cb(f'{T} · New booking (suggested times) · P3 · changes', FD, day(), cover=panel_new())


def slot_menu():
    left, top = 1000, 880
    items = [('plus', 'New booking at 4:00 pm', 'Dr. Bishal Karki · Chair 3'), ('lock', 'Block time', 'Meeting, break or leave'), ('clock', 'Next free slots for…', 'Find a time for a treatment')]
    li = ''.join(f'<button type="button" role="menuitem" style="display: flex; gap: 10px; align-items: flex-start; width: 100%; padding: 10px 12px; border: 0; border-radius: 8px; background: {"var(--neutral)" if i == 0 else "transparent"}; text-align: left; font: inherit">'
                 f'{svg(ic, 16, 1.8)}<span><span style="display: block; font-weight: 500">{a}</span><span style="display: block; font-size: 12px; color: var(--text2)">{b}</span></span></button>' for i, (ic, a, b) in enumerate(items))
    return (f'<div style="position: absolute; left: {left}px; top: {top}px; width: 260px; padding: 6px; border-radius: 12px; background: var(--card); box-shadow: 0 8px 24px rgba(0,0,0,0.18); z-index: 5" role="menu">{li}</div>'
            f'<div aria-hidden="true" style="position: absolute; left: 936px; top: {217 + y(16.0) + 2}px; width: 230px; height: {HP // 2 - 4}px; border-radius: 8px; border: 2px dashed #1b1b1b; background: rgba(0,0,0,0.03)"></div>')


def fd_slot():
    return cb(f'{T} · Empty slot menu · P3 · changes', FD, day(), cover=slot_menu())


def panel_assign():
    opts = (radio(True, 'Dr. Ritu Joshi · free 1:00 to 2:00 after lunch moves', 'Treats whitening most often · would move her lunch to 2:00')
            + radio(False, 'Dr. Bishal Karki · free 1:00 to 2:00', 'Lunch 1:00 to 1:30 overlaps the first half hour', disabled=True)
            + radio(False, 'Kabita Lama · free 1:00 to 2:00', 'Hygienist · whitening is on her list'))
    body = (f'<div style="display: flex; flex-direction: column; gap: 4px; padding: 12px; border-radius: 10px; background: var(--body)"><span style="font-weight: 600">Pooja Rana · Whitening · 1:00–2:00 pm</span>'
            f'<span style="font-size: 13px; color: var(--text2)">Booked online yesterday, 9:40 pm · new patient · agreed to SMS</span></div>'
            + field('Who takes it', f'<div style="display: flex; flex-direction: column; gap: 8px">{opts}</div>', 'Only people who do whitening and are working then are shown.')
            + f'<label style="display: flex; gap: 10px; align-items: center">{switch(True, "Tell the patient")}<span>Tell Pooja who she will see {chip("Follow-up agent", "agent")}</span></label>')
    foot = btn('Assign to Kabita Lama') + btn('Cancel', 'plain')
    return sheet('Assign a practitioner', '1 of 1 unassigned today', [], '', body.replace(radio(True, 'Dr. Ritu Joshi · free 1:00 to 2:00 after lunch moves', 'Treats whitening most often · would move her lunch to 2:00'), radio(False, 'Dr. Ritu Joshi · lunch 1:00 to 1:30', 'Treats whitening most often · would have to move her lunch')).replace(radio(False, 'Kabita Lama · free 1:00 to 2:00', 'Hygienist · whitening is on her list'), radio(True, 'Kabita Lama · free 1:00 to 2:00', 'Hygienist · whitening is on her list')), foot)


def fd_assign():
    return cb(f'{T} · Assign (unassigned online booking) · P3 · changes', FD, day(), cover=panel_assign())


def late_dialog():
    def msg(n, t, txt):
        return (f'<div style="display: flex; flex-direction: column; gap: 6px; padding: 12px; border-radius: 10px; border: 1px solid var(--line)"><div style="display: flex; justify-content: space-between"><span style="font-weight: 600">{n}</span><span style="color: var(--text2); font-size: 13px">{t}</span></div>'
                f'<div style="padding: 8px 12px; border-radius: 10px; background: var(--agent-muted)">{txt}</div></div>')
    body = (p2('Kiran Basnet’s filling is running over, so Dr. Ritu Joshi is about 20 minutes behind. I drafted a message to the next two patients. Nothing is sent until you approve.')
            + msg('Suman Khadka', '12:15 pm · SMS', 'Hi Suman, Dr. Joshi is running about 20 minutes late today. Please come at 12:35 pm instead of 12:15. Sorry for the wait.')
            + msg('Bimala Gurung', '1:30 pm · WhatsApp', 'Hi Bimala, Dr. Joshi is running about 20 minutes late today. Your 1:30 pm crown fitting may start at about 1:50. Sorry for the wait.')
            + small('Times on the calendar stay as booked. If the delay grows, I will ask again.'))
    head = f'<div style="display: flex; gap: 6px">{chip("Follow-up agent drafted", "agent")}</div>'
    return dialog('Tell the next patients?', head + body, btn('Edit', 'neutral') + btn('Not now', 'plain') + btn('Approve and send'), width=560).replace('position: absolute; inset: 0; background: rgba(0,0,0,0.32)', 'position: absolute; inset: 0; z-index: 10; background: rgba(0,0,0,0.32)', 1)


def fd_late():
    return cb(f'{T} · Running late (agent draft) · P3 · new', FD, day(), cover=late_dialog())


def fd_late_sent():
    tick = (f'<div role="status" style="display: flex; align-items: center; gap: 8px; padding: 10px 14px; border-radius: 10px; background: #bce0bb; color: #00490b">'
            f'{svg("check", 16, 2)}<span style="flex: 1 1 auto">Sent to Suman Khadka and Bimala Gurung. Approved by Anita Karki.</span><a href="#" style="color: #00490b; font-weight: 600">Undo</a></div>')
    inner = toolbar() + tick + grid(BOOK) + legend()
    return cb(f'{T} · Running late (sent) · P3 · new', FD, inner)


def fd_empty():
    body = centre('calendar', 'gray', 'No bookings on Saturday 28 November', 'Lalitpur is closed on Saturdays. Bookings made online for a closed day are refused.',
                  btn('Go to Monday', 'neutral') + btn('Change opening hours', 'plain'))
    inner = toolbar(date='Saturday 28 November') + box('', body, pad='40px 20px')
    return cb(f'{T} · Empty (closed day) · P3 · changes', FD, inner)


def fd_loading():
    sk_cols = ''.join(f'<div style="flex: 1 1 0; position: relative; border-left: 1px solid var(--line)">'
                      + ''.join(f'<div style="position: absolute; left: 6px; right: 6px; top: {t}px; height: {h}px; border-radius: 8px; background: #e6e6e6"></div>' for t, h in ((20 + i * 30, 52), (180 + i * 20, 80), (360, 60), (470 - i * 10, 44)))
                      + '</div>' for i in range(4))
    g = (f'<div aria-busy="true" style="border-radius: 12px; border: 1px solid var(--line); background: var(--card); overflow: hidden"><div style="display: flex; height: 48px; border-bottom: 1px solid var(--line)"><div style="flex: 0 0 56px"></div>'
         + ''.join(f'<div style="flex: 1 1 0; padding: 12px; border-left: 1px solid var(--line)">{sk("60%", 14)}</div>' for _ in range(4)) + f'</div><div style="display: flex; height: 576px"><div style="flex: 0 0 56px"></div>{sk_cols}</div></div>')
    inner = toolbar() + attention('clear').replace('Nothing needs attention on the calendar today.', 'Checking what needs attention…') + g
    return cb(f'{T} · Loading · P3 · changes', FD, inner)


def fd_error():
    err = box('', centre('alert', 'red', 'Today’s bookings did not load', 'Nothing has changed. Bookings made online and by agents are still being saved. Try again, or open the bookings list.',
                         btn('Try again', 'neutral') + btn('Open bookings list', 'plain')), pad='40px 20px')
    inner = toolbar() + err
    return cb(f'{T} · Error · P3 · changes', FD, inner)


def fd_paused():
    top = banner('Agents are paused.', 'The AI budget is used up. Confirmations still send from fixed templates. Running-late notices and replies wait for a person.', 'Details')
    att = attention().replace('<strong>Dr. Joshi is running 20 min late.</strong> 2 patients are next.', '<strong>Dr. Joshi is running 20 min late.</strong> Agents are paused: message the next 2 patients yourself.').replace(
        f'background: var(--agent-muted); color: var(--on-agent-muted); font-size: 12px; font-weight: 600">{svg("spark", 12, 2)}Tell them', 'background: var(--neutral); color: var(--text); font-size: 12px; font-weight: 600">Write to them')
    inner = toolbar() + att + grid(BOOK) + legend()
    return cb(f'{T} · Agents paused · P3 · changes', FD, inner, top=top, badge=16)


# ---------------------------------------------------------------- other views

def four_day():
    days = ['Tue 24', 'Wed 25', 'Thu 26', 'Fri 27']
    fill = [(21, 26, 'Full'), (14, 26, ''), (9, 26, 'Quiet'), (17, 26, '')]
    heads = ''.join(f'<div style="flex: 1 1 0; padding: 10px; border-left: 1px solid var(--line)"><div style="font-weight: 600">{d}</div><div style="display: flex; align-items: center; gap: 6px; margin-top: 4px">'
                    f'<div style="flex: 1 1 auto; height: 6px; border-radius: 9999px; background: #e2e2e2; overflow: hidden"><div style="width: {int(a / b * 100)}%; height: 100%; background: #1b1b1b"></div></div>'
                    f'<span style="font-size: 12px; color: var(--text2); white-space: nowrap">{a} of {b} slots{(" · " + n) if n else ""}</span></div></div>' for d, (a, b, n) in zip(days, fill))
    # one practitioner, four days (Dr. Ritu Joshi)
    bks = [b for b in BOOK if b[0] == 1]
    other = [(1, 10.0, 11.0, 'Laxmi Thapa', 'Root canal, visit 2', 'confirmed', 'agent'), (1, 11.25, 12.0, 'Anil KC', 'Filling', 'notconfirmed', ''),
             (1, 14.0, 15.0, 'Rita Shah', 'Crown preparation', 'confirmed', 'agent')]
    cols = ''
    for i, d in enumerate(days):
        src = bks if i == 0 else other[: 3 - (i % 2)] if i < 3 else other
        cols += f'<div style="flex: 1 1 0; min-width: 0; position: relative; border-left: 1px solid var(--line)">{"".join(card((0,) + b[1:]) for b in src)}</div>'
    gh = (H1 - H0) * HP
    hrs = ''.join(f'<div style="position: absolute; top: {y(h) - 7}px; right: 8px; font-size: 11px; color: var(--text2)">{ampm(h).replace(":00", "")}</div>' for h in range(H0 + 1, H1))
    lines = ''.join(f'<div style="position: absolute; left: 0; right: 0; top: {y(h)}px; border-top: 1px solid var(--line)"></div>' for h in range(H0, H1))
    g = (f'<div style="border-radius: 12px; border: 1px solid var(--line); background: var(--card); overflow: hidden"><div style="display: flex; border-bottom: 1px solid var(--line)"><div style="flex: 0 0 56px"></div>{heads}</div>'
         f'<div style="position: relative; height: {gh}px; display: flex"><div style="flex: 0 0 56px; position: relative">{hrs}</div><div style="position: absolute; left: 56px; right: 0; top: 0; bottom: 0">{lines}</div>{cols}</div></div>')
    inner = toolbar('4 days', 'Tue 24 – Fri 27 November', 'Dr. Ritu Joshi') + g + legend()
    return cb(f'{T} · 4 days (one practitioner) · P3 · new', FD, inner)


def week():
    days = ['Sun 22', 'Mon 23', 'Tue 24', 'Wed 25', 'Thu 26', 'Fri 27', 'Sat 28']
    rows = ''
    for p_i, p in enumerate(PRACS):
        cells = ''
        for d_i, d in enumerate(days):
            if d_i == 6:
                cells += '<td style="padding: 8px; border-left: 1px solid var(--line); background: repeating-linear-gradient(135deg, rgba(0,0,0,0.04) 0 6px, transparent 6px 12px); color: var(--text2); font-size: 12px">Closed</td>'
                continue
            WK = {0: [3, 4, 4, 3, 2, 4], 1: [6, 7, 7, 6, 5, 7], 2: [5, 6, 5, 7, 4, 6], 3: [6, 8, 5, 7, 6, 8]}
            CAP = {0: 4, 1: 8, 2: 8, 3: 9}
            n = WK[p_i][d_i]
            cap = CAP[p_i]
            pct = min(100, int(n / cap * 100))
            nc = {(0, 2): 1, (1, 2): 2, (2, 1): 1, (3, 3): 1, (1, 5): 1}.get((p_i, d_i), 0)
            st = f'<span style="font-size: 12px; color: #4b3900; font-weight: 600">{nc} not confirmed</span>' if nc else '<span style="font-size: 12px; color: var(--text2)">All confirmed</span>'
            today = 'background: #fafafa; ' if d_i == 2 else ''
            cells += (f'<td style="{today}padding: 10px; border-left: 1px solid var(--line); vertical-align: top"><div style="display: flex; justify-content: space-between; font-variant-numeric: tabular-nums"><span style="font-weight: 600">{n} bookings</span><span style="color: var(--text2); font-size: 12px">{pct}% full</span></div>'
                      f'<div style="height: 6px; border-radius: 9999px; background: #e2e2e2; overflow: hidden; margin: 6px 0"><div style="width: {pct}%; height: 100%; background: #1b1b1b"></div></div>{st}</td>')
        ini, name, chair, hours, _ = p
        rows += (f'<tr style="border-top: 1px solid var(--line)"><th scope="row" style="text-align: left; padding: 10px 12px; width: 200px"><div style="font-weight: 600">{name}</div><div style="color: var(--text2); font-size: 12px; font-weight: 400">{chair}</div></th>{cells}</tr>')
    hd = ''.join(f'<th scope="col" style="text-align: left; padding: 10px; border-left: 1px solid var(--line); {"background: #fafafa; " if i == 2 else ""}font-weight: 600">{d}{" · today" if i == 2 else ""}</th>' for i, d in enumerate(days))
    t = f'<div style="border-radius: 12px; border: 1px solid var(--line); background: var(--card); overflow: hidden"><table style="width: 100%; border-collapse: collapse"><thead><tr><th></th>{hd}</tr></thead><tbody>{rows}</tbody></table></div>'
    note = small('Week shows how full each practitioner is. Click a cell to open that day, or pick one practitioner to see their week hour by hour.')
    inner = toolbar('Week', '22 – 28 November', 'By practitioner') + t + note
    return cb(f'{T} · Week (how full) · P3 · new', FD, inner)


def month():
    import calendar as pycal
    weeks = pycal.Calendar(firstweekday=6).monthdayscalendar(2026, 11)
    hd = ''.join(f'<th scope="col" style="text-align: left; padding: 8px 10px; font-size: 12px; color: var(--text2); font-weight: 600">{d}</th>' for d in ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'])
    body = ''
    for w in weeks:
        tds = ''
        for i, d in enumerate(w):
            if d == 0:
                tds += '<td style="border-top: 1px solid var(--line); border-left: 1px solid var(--line); background: #fafafa"></td>'
                continue
            closed = i == 6
            n = (d * 7) % 23 + 6 if not closed else 0
            pct = min(100, int(n / 26 * 100))
            today = d == 24
            inner = ('<span style="font-size: 12px; color: var(--text2)">Closed</span>' if closed else
                     f'<span style="font-size: 13px; font-variant-numeric: tabular-nums">{n} bookings</span><div style="height: 6px; border-radius: 9999px; background: #e2e2e2; overflow: hidden; margin-top: 6px"><div style="width: {pct}%; height: 100%; background: #1b1b1b"></div></div>')
            dn = f'<span style="display: inline-flex; align-items: center; justify-content: center; min-width: 24px; height: 24px; border-radius: 9999px; {"background: #1b1b1b; color: #ffffff; " if today else ""}font-weight: 600">{d}</span>'
            tds += f'<td style="vertical-align: top; height: 92px; padding: 8px 10px; border-top: 1px solid var(--line); border-left: 1px solid var(--line)"><div style="display: flex; flex-direction: column; gap: 6px">{dn}{inner}</div></td>'
        body += f'<tr>{tds}</tr>'
    t = f'<div style="border-radius: 12px; border: 1px solid var(--line); background: var(--card); overflow: hidden"><table style="width: 100%; border-collapse: collapse; table-layout: fixed"><thead><tr>{hd}</tr></thead><tbody>{body}</tbody></table></div>'
    inner = toolbar('Month', 'November 2026', 'Lalitpur branch') + t + small('The bar is how full the day is across all practitioners. Click a day to open it.')
    return cb(f'{T} · Month (how full) · P3 · new', FD, inner)


# ---------------------------------------------------------------- bookings list

def bookings_list():
    cols = ['Time', 'Patient', 'Treatment', 'Practitioner', 'Status', 'Confirmed by', 'Paid']
    rows = [(b[1], b[3], b[4], PRACS[b[0]][1], b[5], 'agent' in b[6]) for b in sorted(BOOK, key=lambda x: x[1])][:12]
    h = ''.join(f'<th scope="col" style="text-align: left; padding: 8px 12px; font-size: 12px; font-weight: 600; color: var(--text2); white-space: nowrap">{c}</th>' for c in cols)
    body = ''
    for s, n, tr, pr, st, ag in rows:
        lab, tone, _, _ = STATUS[st]
        by = chip('Follow-up agent', 'agent') if ag and st in ('confirmed', 'done', 'arrived') else ('<span style="color: var(--text2)">Front desk</span>' if st != 'notconfirmed' else '<span style="color: var(--text2)">Not yet</span>')
        paid = chip('Paid', 'green') if st == 'done' else '<span style="color: var(--text2)">—</span>'
        body += (f'<tr style="border-top: 1px solid var(--line)"><td style="padding: 10px 12px; font-variant-numeric: tabular-nums; color: var(--text2)">{ampm(s)}</td><td style="padding: 10px 12px"><a href="#" style="font-weight: 600; text-decoration: none">{n}</a></td>'
                 f'<td style="padding: 10px 12px">{tr}</td><td style="padding: 10px 12px; color: var(--text2)">{pr}</td><td style="padding: 10px 12px">{chip(lab, tone)}</td><td style="padding: 10px 12px">{by}</td><td style="padding: 10px 12px">{paid}</td></tr>')
    srch = (f'<label style="flex: 0 0 300px; display: flex; align-items: center; gap: 8px; height: 36px; box-sizing: border-box; padding: 0 12px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16); background: var(--card); color: #6a6a6a">'
            f'{svg("search", 16, 1.8)}Search name, phone or booking number</label>')
    flt = f'<div style="display: flex; gap: 8px; align-items: center; flex-wrap: wrap; padding: 0 12px">{srch}{dd("Today")}{dd("All practitioners")}{dd("Any status")}{dd("Confirmed by: anyone")}<span style="flex: 1 1 auto"></span>{btn("Download CSV", "neutral")}</div>'
    tbl = box('', flt + f'<table style="width: 100%; border-collapse: collapse"><thead><tr>{h}</tr></thead><tbody>{body}</tbody></table>', pad='16px 8px 8px', gap=10)
    head = (f'<div style="display: flex; align-items: center; gap: 12px"><div style="flex: 1 1 auto"><h1 style="margin: 0; font-size: 24px; font-weight: 600">Bookings</h1>'
            f'<div style="color: var(--text2)">Every booking as a list. 21 today at Lalitpur.</div></div>{btn("Open calendar", "neutral")}{btn("New booking", "primary", 36, "plus")}</div>')
    return cb(f'Bookings list · Front desk · Normal · P3 · changes', FD, head + tbl)


# ---------------------------------------------------------------- practitioner (desktop)

def pr_day():
    bks = [(0,) + b[1:] for b in BOOK if b[0] == 1]
    pr = [PRACS[1]]
    g = grid(bks, pracs=pr, unassigned=False)
    nxt = side_card('Next: Suman Khadka at 12:15', [
        f'<div style="display: flex; gap: 6px; flex-wrap: wrap">{chip("Allergy: penicillin", "red")}{chip("Confirmed", "green")}</div>',
        kv2('Extraction', 'Upper right wisdom tooth (18) · 45 min'),
        kv2('Scribe summary', 'X-ray from 3 Nov: partly erupted, no infection noted. Last BP 150/95 on 12 Oct. Nervous about injections.'),
        kv2('Asked by SMS', '“Can I drive home after?” Front desk will answer.')], f'<div style="display: flex; gap: 8px">{btn("Open chart", "neutral", 32)}{btn("Start consultation", "primary", 32)}</div>')
    late = side_card('You are running 20 min late', [p2('Kiran Basnet’s filling is past its end time. Front desk can tell your next two patients; the agent has a draft ready for them.'),
                                                     small('You don’t need to do anything.')])
    lay = (f'<div style="display: grid; grid-template-columns: minmax(0, 1fr) 340px; gap: 24px; align-items: start"><div>{g}</div><div style="display: flex; flex-direction: column; gap: 16px">{nxt}{late}</div></div>')
    tb = toolbar(by='My column', role=PR).replace(dd('All practitioners', 'filter'), '').replace(btn('New booking', 'primary', 36, 'plus'), btn('New booking', 'neutral', 36, 'plus'))
    return cb('Calendar · Practitioner · Day (my column) · P3 · changes', PR, tb + lay + legend())


BOARDS = [
    ('CalFrontDeskDay', '', fd_day), ('CalFrontDeskHover', '', fd_hover), ('CalFrontDeskPanel', '', fd_panel), ('CalFrontDeskMessages', '', fd_messages),
    ('CalFrontDeskHistory', '', fd_history), ('CalFrontDeskNew', '', fd_new), ('CalFrontDeskSlot', '', fd_slot), ('CalFrontDeskAssign', '', fd_assign),
    ('CalFrontDeskLate', '', fd_late), ('CalFrontDeskLateSent', '', fd_late_sent), ('CalFrontDeskEmpty', '', fd_empty), ('CalFrontDeskLoading', '', fd_loading),
    ('CalFrontDeskError', '', fd_error), ('CalFrontDeskPaused', '', fd_paused), ('CalFrontDeskFourDay', '', four_day), ('CalFrontDeskWeek', '', week),
    ('CalFrontDeskMonth', '', month), ('CalFrontDeskList', '', bookings_list), ('CalPractitionerDay', '', pr_day),
]

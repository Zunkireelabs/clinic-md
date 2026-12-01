# Phone Calendar: opens as an agenda (a list of the day), not as squeezed columns. Practitioner first; owner sees the branch.
from phone import *
from cal import BOOK, PRACS, STATUS, ampm, t12

ICON.update({'list': 'M8 6h12M8 12h12M8 18h12M4 6h.01M4 12h.01M4 18h.01', 'cols': 'M4 5h4v14H4zM10 5h4v14h-4zM16 5h4v14h-4z', 'plus': 'M12 5v14M5 12h14'})


def cal_head(title, sub, mode='Agenda'):
    seg = ''.join(f'<button type="button" aria-pressed="{"true" if m == mode else "false"}" aria-label="{m}" style="width: 44px; height: 36px; border-radius: 8px; border: 0; '
                  f'background: {"var(--card)" if m == mode else "transparent"}; box-shadow: {"0 1px 2px rgba(0,0,0,0.12)" if m == mode else "none"}; display: flex; align-items: center; justify-content: center">{svg("list" if m == "Agenda" else "cols", 18, 1.8)}</button>'
                  for m in ('Agenda', 'Columns'))
    days = ''.join(f'<button type="button" aria-pressed="{"true" if d == "Tue 24" else "false"}" style="flex: 1 1 0; height: 52px; border-radius: 10px; border: 0; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 2px; '
                   f'background: {"#1b1b1b" if d == "Tue 24" else "transparent"}; color: {"#ffffff" if d == "Tue 24" else "var(--text)"}"><span style="font-size: 12px; opacity: 0.8">{d.split()[0]}</span><span style="font-weight: 600">{d.split()[1]}</span></button>'
                   for d in ['Sun 22', 'Mon 23', 'Tue 24', 'Wed 25', 'Thu 26', 'Fri 27'])
    return (f'<div style="display: flex; flex-direction: column; gap: 12px"><div style="display: flex; align-items: center; gap: 8px"><div style="flex: 1 1 auto"><h1 style="margin: 0; font-size: 24px; font-weight: 600">{title}</h1>'
            f'<div style="color: var(--text2); font-size: 14px">{sub}</div></div><div role="group" aria-label="View" style="display: flex; gap: 2px; padding: 2px; border-radius: 10px; background: var(--neutral)">{seg}</div></div>'
            f'<div style="display: flex; gap: 4px">{days}</div></div>')


def arow(b, now_after=False, who=None):
    col, s, e, name, tr, st, fl = b
    lab, tone, _, faded = STATUS[st]
    chips = [chip('In chair · 10 min over', 'yellow') if 'over' in fl else chip(lab, tone)]
    if 'alert:' in fl:
        chips.append(chip(fl.split('alert:')[1].split()[0], 'red'))
    if 'new' in fl:
        chips.append(chip('New'))
    ag = (f'<span aria-label="Confirmed by the Follow-up agent" style="width: 20px; height: 20px; border-radius: 9999px; background: var(--agent-muted); color: var(--on-agent-muted); display: inline-flex; align-items: center; justify-content: center">{svg("spark", 12, 2.2)}</span>'
          if 'agent' in fl and st in ('confirmed', 'done', 'arrived') else '')
    w = f'<span style="display: block; color: var(--text2); font-size: 14px">{who}</span>' if who else ''
    op = 'opacity: 0.55; ' if faded else ''
    return (f'<a href="#" style="{op}display: flex; gap: 12px; padding: 12px 16px; min-height: 44px; text-decoration: none; color: var(--text); border-top: 1px solid var(--line)">'
            f'<span style="flex: 0 0 56px; display: flex; flex-direction: column"><span style="font-weight: 600; font-variant-numeric: tabular-nums">{t12(s)}</span><span style="color: var(--text2); font-size: 12px">{ampm(e)}</span></span>'
            f'<span style="flex: 1 1 auto; min-width: 0"><span style="display: flex; align-items: center; gap: 6px"><span style="font-weight: 600">{name}</span>{ag}</span>'
            f'<span style="display: block; color: var(--text2); font-size: 14px">{tr}</span>{w}<span style="display: flex; gap: 4px; flex-wrap: wrap; margin-top: 6px">{"".join(chips)}</span></span></a>')


def now_line():
    return (f'<div aria-label="Now, 11:20 am" style="display: flex; align-items: center; gap: 8px; padding: 0 16px; height: 0; position: relative">'
            f'<span style="position: absolute; left: 16px; top: -10px; height: 20px; padding: 0 8px; border-radius: 9999px; background: #1b1b1b; color: #ffffff; font-size: 12px; font-weight: 600; line-height: 20px">11:20 now</span>'
            f'<span style="position: absolute; left: 96px; right: 16px; top: 0; border-top: 2px solid #1b1b1b"></span></div>')


def pr_agenda():
    bs = [b for b in BOOK if b[0] == 1]
    before = ''.join(arow(b) for b in bs if b[1] < 11.3)
    after = ''.join(arow(b) for b in bs if b[1] > 11.3)
    lst = f'<div style="margin: 0 -16px; background: var(--card); border-bottom: 1px solid var(--line)">{before}{now_line()}<div style="height: 8px"></div>{after}</div>'
    late = pcard(chip('Running 20 min late', 'yellow'), '11:20 am', 'Kiran Basnet’s filling is past its end time',
                 'Front desk can tell your next two patients; the agent has a draft ready for them. You don’t need to do anything.')
    nxt = pcard(chip('Next', 'gray') + chip('Scribe summary', 'agent'), '12:15 pm', 'Suman Khadka · extraction, wisdom tooth (18)',
                f'<div style="display: flex; gap: 4px; flex-wrap: wrap; margin-bottom: 6px">{chip("Allergy: penicillin", "red")}{chip("Confirmed", "green")}</div>'
                'X-ray from 3 Nov: partly erupted, no infection noted. Last BP 150/95 on 12 Oct. Nervous about injections.', '', 'Start consultation', ('Open chart',))
    body = cal_head('My day', 'Tuesday 24 November · 7 patients · Chair 2') + late + nxt + lst
    return pboard('Calendar · Practitioner · Agenda (normal) · Phone · P3 · new', PRAC, body, 'Calendar')


def pr_sheet():
    bs = [b for b in BOOK if b[0] == 1]
    lst = f'<div style="margin: 0 -16px; background: var(--card); border-bottom: 1px solid var(--line)">{"".join(arow(b) for b in bs[:4])}</div>'

    def kv(k, v):
        return f'<div style="display: flex; flex-direction: column; gap: 2px; padding: 8px 0; border-top: 1px solid var(--line)"><span style="color: var(--text2); font-size: 12px">{k}</span><span style="font-size: 15px">{v}</span></div>'
    inner = (f'<div style="width: 40px; height: 4px; border-radius: 9999px; background: #c6c6c6; align-self: center"></div>'
             f'<div style="display: flex; align-items: flex-start; gap: 8px"><div style="flex: 1 1 auto"><div style="font-weight: 600; font-size: 17px">Suman Khadka</div><div style="color: var(--text2); font-size: 14px">12:15–1:00 pm · Chair 2</div></div>'
             f'<button type="button" aria-label="Close" style="width: 44px; height: 44px; border: 0; background: transparent">{svg("x", 20, 2)}</button></div>'
             f'<div style="display: flex; gap: 4px; flex-wrap: wrap">{chip("Confirmed", "green")}{chip("Confirmed by the Follow-up agent", "agent")}{chip("Allergy: penicillin", "red")}</div>'
             + '<div>' + kv('Treatment', 'Extraction, upper right wisdom tooth (18) · 45 min') + kv('Before the visit', 'X-ray from 3 Nov: partly erupted, no infection noted.')
             + kv('Asked by SMS', '“Can I drive home after?” Front desk will answer.') + '</div>'
             + f'{pbtn("Start consultation", "primary", True)}<div style="display: flex; gap: 8px">{pbtn("Open chart", "neutral")}{pbtn("Messages", "neutral")}</div>')
    cover = (f'<div style="position: absolute; inset: 0; background: rgba(0,0,0,0.32); display: flex; align-items: flex-end">'
             f'<div role="dialog" aria-modal="true" aria-label="Booking: Suman Khadka" style="width: 100%; box-sizing: border-box; padding: 8px 16px 32px; border-radius: 16px 16px 0 0; background: var(--card); display: flex; flex-direction: column; gap: 12px">{inner}</div></div>')
    body = cal_head('My day', 'Tuesday 24 November · 7 patients · Chair 2') + lst
    return pboard('Calendar · Practitioner · Booking sheet · Phone · P3 · new', PRAC, body, 'Calendar', cover=cover, h=844)


def ow_day():
    groups = ''
    for i, p in enumerate(PRACS):
        bs = [b for b in BOOK if b[0] == i and b[1] > 11.3]
        n_all = len([b for b in BOOK if b[0] == i])
        head = (f'<div style="display: flex; align-items: center; gap: 10px; padding: 12px 16px; border-top: 1px solid var(--line); background: #fafafa">'
                f'<span style="flex: 0 0 28px; height: 28px; border-radius: 9999px; background: #e2e2e2; display: flex; align-items: center; justify-content: center; font-weight: 600; font-size: 11px">{p[0]}</span>'
                f'<span style="flex: 1 1 auto; font-weight: 600">{p[1]}</span>'
                + (chip('20 min late', 'yellow') if p[4] == 'late' else f'<span style="color: var(--text2); font-size: 14px">{n_all} today</span>') + '</div>')
        rows = ''.join(arow(b) for b in bs[:2]) if bs else '<div style="padding: 12px 16px; color: var(--text2); font-size: 14px; border-top: 1px solid var(--line)">Finished for the day at 1:00 pm</div>'
        groups += head + rows
    att = pcard(chip('Needs attention', 'yellow'), '', '3 things on today’s calendar',
                '<div style="display: flex; flex-direction: column; gap: 6px"><span>Dr. Joshi is running 20 min late; front desk has a draft for the next 2 patients.</span>'
                '<span>1 online booking has no practitioner (Pooja Rana, 1:00 pm).</span><span>2 patients are not confirmed for today.</span></div>', '', '', ())
    body = (cal_head('Lalitpur today', 'Tuesday 24 November · 21 bookings · 81% full') + att
            + section('Coming up', f'<div style="margin: 0 -16px; background: var(--card); border-bottom: 1px solid var(--line)">{groups}</div>', link('Full day')))
    return pboard('Calendar · Owner · Branch day · Phone · P3 · new', OWN, body, 'Calendar')


BOARDS = [('PhoneCalPractitionerAgenda', '', pr_agenda), ('PhoneCalPractitionerSheet', '', pr_sheet), ('PhoneCalOwnerDay', '', ow_day)]

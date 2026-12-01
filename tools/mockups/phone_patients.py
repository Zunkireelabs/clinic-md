# Phone Patients (390 wide). Practitioner has Patients as a tab; the owner reaches it through More or search.
# The record stacks: header, alerts, actions, then tabs as a scrolling row; the side column moves below the content.
from phone import *
from patients import ICON as _I  # noqa: F401  (loads the shared icons)

ICON.update({'family': 'M8 11a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM16 11a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM2 20c0-3 2.7-5 6-5s6 2 6 5M14 15.2c.6-.1 1.3-.2 2-.2 3.3 0 6 2 6 5',
             'msg': 'M4 5h16v11H8l-4 4z', 'form': 'M6 3h12v18H6zM9 8h6M9 12h6M9 16h3', 'note': 'M6 3h9l4 4v14H6zM14 3v5h5M9 13h6M9 17h4', 'pay': 'M3 7h18v10H3zM3 11h18',
             'visit': 'M4 6h16v14H4zM4 11h16M8 3v5M16 3v5', 'xray': 'M4 5h16v14H4zM9 9v6M15 9v6M9 12h6', 'plus': 'M12 5v14M5 12h14'})


def psearch(ph='Search name, phone or P-number'):
    return (f'<label style="display: flex; align-items: center; gap: 10px; height: 48px; box-sizing: border-box; padding: 0 14px; border-radius: 12px; border: 1px solid rgba(0,0,0,0.16); background: var(--card); color: #6a6a6a">'
            f'{svg("search", 18, 1.8)}{ph}</label>')


def pseg(opts, on):
    return ('<div role="tablist" style="display: flex; gap: 2px; padding: 2px; border-radius: 10px; background: var(--neutral)">'
            + ''.join(f'<button type="button" role="tab" aria-selected="{"true" if o == on else "false"}" style="flex: 1 1 0; height: 40px; border-radius: 8px; border: 0; font-weight: 500; font-size: 14px; '
                      f'background: {"var(--card)" if o == on else "transparent"}; box-shadow: {"0 1px 2px rgba(0,0,0,0.12)" if o == on else "none"}">{o}</button>' for o in opts) + '</div>')


def prow(t, name, sub, chips, last=''):
    l = f'<span style="display: block; color: var(--text2); font-size: 14px; margin-top: 4px">{last}</span>' if last else ''
    return (f'<a href="#" style="display: flex; gap: 12px; padding: 14px 16px; text-decoration: none; color: var(--text); border-top: 1px solid var(--line)">'
            f'<span style="flex: 0 0 64px; font-weight: 600; font-variant-numeric: tabular-nums; font-size: 15px">{t}</span>'
            f'<span style="flex: 1 1 auto; min-width: 0"><span style="display: block; font-weight: 600">{name}</span><span style="display: block; color: var(--text2); font-size: 14px">{sub}</span>'
            f'<span style="display: flex; gap: 4px; flex-wrap: wrap; margin-top: 6px">{"".join(chips)}</span>{l}</span>{svg("chev", 18, 2, "#6a6a6a")}</a>')


def pr_list():
    rows = (prow('12:15 pm', 'Suman Khadka', 'Extraction, wisdom tooth (18)', [chip('Allergy: penicillin', 'red'), chip('1 alert to confirm'), chip('Consent not signed', 'yellow')],
                 'Last note 3 Nov: pericoronitis of 18; extract if symptoms persist.')
            + prow('2:00 pm', 'Gita Tamang', 'Check-up', [chip('Pregnant · 24 weeks', 'yellow')], 'No X-rays while pregnant.')
            + prow('4:30 pm', 'Anju Lama', 'Root canal, 46 · visit 2 of 3', [chip('Forms done', 'green')]))
    lst = f'<div style="margin: 0 -16px; background: var(--card); border-bottom: 1px solid var(--line)">{rows}</div>'
    recent = ''.join(f'<a href="#" style="display: flex; align-items: center; gap: 12px; padding: 12px 16px; min-height: 44px; text-decoration: none; color: var(--text); border-top: 1px solid var(--line)">{avatar(i, 36)}'
                     f'<span style="flex: 1 1 auto"><span style="display: block; font-weight: 600">{n}</span><span style="display: block; color: var(--text2); font-size: 14px">{s}</span></span>{svg("chev", 18, 2, "#6a6a6a")}</a>'
                     for i, n, s in (('KB', 'Kiran Basnet', 'Seen today 11:30 am · filling 36'), ('RM', 'Ramesh Maharjan', 'Seen 21 Oct · crown 14'), ('NR', 'Nisha Rai', 'Seen 30 Oct · cleaning')))
    rec = f'<div style="margin: 0 -16px; background: var(--card); border-bottom: 1px solid var(--line)">{recent}</div>'
    body = (f'<div style="display: flex; flex-direction: column; gap: 12px"><h1 style="margin: 0; font-size: 24px; font-weight: 600">Patients</h1>{psearch()}{pseg(["Today", "Mine", "All"], "Today")}</div>'
            + section('Still to see today', lst, count='3') + section('Recently seen', rec))
    return pboard('Patients · Practitioner · Today · Phone · P3 · changes', PRAC, body, 'Patients')


def rec_head(role, tab='Overview'):
    acts = (pbtn('Message', 'neutral', icon='msg') + pbtn('Call', 'neutral', icon='phone'))
    tabs = ['Overview', 'Timeline', 'Visits', 'Plans', 'Photos', 'Forms'] + (['Money'] if role == OWN else [])
    tb = ''.join(f'<a href="#" role="tab" aria-selected="{"true" if t == tab else "false"}" style="flex: 0 0 auto; height: 44px; display: inline-flex; align-items: center; padding: 0 2px; text-decoration: none; font-weight: {600 if t == tab else 500}; '
                 f'color: {"var(--text)" if t == tab else "var(--text2)"}; border-bottom: 2px solid {"#1b1b1b" if t == tab else "transparent"}">{t}</a>' for t in tabs)
    alerts = (f'<div style="display: flex; gap: 6px; flex-wrap: wrap">{chip("Allergy: penicillin", "red")}{chip("High BP · 150/95", "yellow")}{chip("Nervous about injections")}'
              f'{chip("Not confirmed: diabetes")}</div>')
    return (f'<div style="display: flex; flex-direction: column; gap: 12px"><div style="display: flex; gap: 12px; align-items: center">{avatar("SK", 52)}<div style="min-width: 0">'
            f'<h1 style="margin: 0; font-size: 22px; font-weight: 600; line-height: 1.25">Suman Khadka</h1><div style="color: var(--text2); font-size: 14px">P-01287 · 41 · Male · Khadka family</div></div></div>'
            f'{alerts}<div style="display: flex; gap: 8px">{acts}</div>'
            f'<nav role="tablist" aria-label="Patient record" style="display: flex; gap: 20px; overflow: hidden; margin: 0 -16px; padding: 0 16px; border-bottom: 1px solid var(--line)">{tb}</nav></div>')


def pr_record():
    nxt = pcard(chip('Today', 'green') + chip('Confirmed', 'green'), '12:15 pm', 'Extraction, wisdom tooth (18)', 'Chair 2 · Lalitpur. Consent not signed yet; front desk has it.', '', 'Start consultation', ())
    handoff = pcard(chip('Follow-up agent handed off', 'agent'), '9:41 am', 'Can he eat before the extraction?',
                    '“Suman asked on WhatsApp. It is clinical, so I did not answer. I told him the clinic will reply before 11:30 am.”', '', 'Take over', ())
    confirm = pcard(chip('To confirm'), '20 Nov', 'Alert from his intake form: diabetes', 'He wrote: “sugar, on metformin”. Check it before today’s extraction.', '', 'Confirm the alert', ('Edit',))
    note = pcard(chip('Scribe drafted', 'agent') + chip('Reviewed by you'), '3 Nov', 'Latest note: X-ray and check-up',
                 'Pericoronitis of 18. Caries 36, 46. Plan: extract 18 if symptoms persist; fill 36 and 46.', '', '', ('Open visit',))
    body = rec_head(PRAC) + section('Needs you', handoff + confirm, count='2') + nxt + note
    return pboard('Patient record · Practitioner · Overview · Phone · P3 · changes', PRAC, body, 'Patients', back='Patients', back_title='Patient')


def tl(icon, title, who, time, detail='', agent=False):
    ic = (f'<span style="flex: 0 0 32px; height: 32px; border-radius: 9999px; background: {"var(--agent-muted)" if agent else "var(--card)"}; border: {"0" if agent else "1px solid var(--line)"}; '
          f'color: {"var(--on-agent-muted)" if agent else "var(--text)"}; display: flex; align-items: center; justify-content: center">{svg("spark" if agent else icon, 15, 1.8)}</span>')
    d = f'<div style="margin-top: 6px; padding: 10px 12px; border-radius: 10px; background: var(--card); border: 1px solid var(--line); font-size: 15px">{detail}</div>' if detail else ''
    return (f'<div style="display: flex; gap: 12px">{ic}<div style="flex: 1 1 auto; min-width: 0"><div style="display: flex; gap: 8px; align-items: baseline"><span style="flex: 1 1 auto; font-weight: 600">{title}</span>'
            f'<span style="color: var(--text2); font-size: 12px; white-space: nowrap">{time}</span></div><div style="display: flex; gap: 6px; flex-wrap: wrap; margin-top: 4px">{who}</div>{d}</div></div>')


def pr_timeline():
    filt = ''.join(f'<button type="button" aria-pressed="{"true" if f == "All" else "false"}" style="flex: 0 0 auto; height: 36px; padding: 0 12px; border-radius: 10px; border: 0; font-size: 14px; font-weight: 500; '
                   f'background: {"var(--neutral)" if f == "All" else "transparent"}; color: {"var(--text)" if f == "All" else "var(--text2)"}">{f}</button>' for f in ('All', 'Visits', 'Notes', 'Messages', 'Forms'))
    day = lambda t: f'<div style="font-size: 14px; font-weight: 600; color: var(--text2)">{t}</div>'
    items = (day('Today') + tl('msg', 'Handed off a clinical question', chip('Follow-up agent', 'agent'), '9:41 am', '“He asked if he can eat before the extraction. I did not answer.”', True)
             + tl('msg', 'Message from Suman', chip('WhatsApp'), '9:40 am', '<span style="font-family: \'Noto Sans Devanagari\', sans-serif; line-height: 1.6">आज दाँत निकाल्नु अघि खाना खान मिल्छ?</span>')
             + day('Yesterday') + tl('check', 'Booking confirmed', chip('Follow-up agent', 'agent'), '9:15 am', '', True)
             + tl('msg', 'Reminder sent', chip('Follow-up agent drafted', 'agent') + chip('Approved by Anita Karki'), '9:02 am', '', True)
             + day('20 Nov') + tl('form', 'Medical history form filled', chip('By Suman'), '7:42 pm', 'New: diabetes, on metformin. Not confirmed.')
             + day('3 Nov') + tl('note', 'Clinical note signed', chip('Scribe drafted', 'agent') + chip('Reviewed by you'), '4:12 pm'))
    body = rec_head(PRAC, 'Timeline') + f'<div style="display: flex; gap: 4px; overflow: hidden; margin: -8px 0">{filt}</div>' + f'<div style="display: flex; flex-direction: column; gap: 16px">{items}</div>'
    return pboard('Patient record · Practitioner · Timeline · Phone · P3 · new', PRAC, body, 'Patients', back='Patients', back_title='Patient')


def pr_confirm_sheet():
    seg = ''.join(f'<button type="button" role="radio" aria-checked="{"true" if o == "Caution" else "false"}" style="flex: 1 1 0; height: 44px; border-radius: 10px; border: {"2px solid #1b1b1b" if o == "Caution" else "1px solid var(--line)"}; background: var(--card); font-weight: 500">{o}</button>' for o in ('Note', 'Caution', 'Danger'))
    sheet = (f'<div style="position: absolute; inset: 0; background: rgba(0,0,0,0.32); z-index: 10; display: flex; align-items: flex-end">'
             f'<div role="dialog" aria-modal="true" aria-labelledby="cs" style="width: 100%; box-sizing: border-box; padding: 8px 16px 32px; border-radius: 16px 16px 0 0; background: var(--card); display: flex; flex-direction: column; gap: 16px">'
             f'<div style="align-self: center; width: 40px; height: 4px; border-radius: 9999px; background: #c6c6c6"></div>'
             f'<h2 id="cs" style="margin: 0; font-size: 20px; font-weight: 600">Confirm the alert</h2>'
             f'<div style="color: var(--text2); font-size: 14px">From Suman’s intake form, 20 Nov: “sugar, on metformin”.</div>'
             f'<label style="display: flex; flex-direction: column; gap: 6px"><span style="font-weight: 600">Alert</span><span style="height: 48px; box-sizing: border-box; display: flex; align-items: center; padding: 0 14px; border-radius: 10px; border: 2px solid #1b1b1b">Type 2 diabetes, on metformin</span></label>'
             f'<div style="display: flex; flex-direction: column; gap: 6px"><span style="font-weight: 600">How serious</span><div role="radiogroup" style="display: flex; gap: 8px">{seg}</div></div>'
             f'{pbtn("Confirm", "primary", True)}<div style="display: flex; gap: 8px">{pbtn("Cancel", "neutral")}{pbtn("Remove alert", "plain")}</div></div></div>')
    body = rec_head(PRAC)
    return pboard('Patient record · Practitioner · Confirm alert (sheet) · Phone · P3 · new', PRAC, body, 'Patients', back='Patients', back_title='Patient', cover=sheet)


def own_record():
    money = pcard(chip('NPR 1,500 due', 'yellow'), 'from 3 Nov', 'Money', 'Paid NPR 24,500 across 6 visits. Today’s extraction: NPR 8,000 at the visit. Plan: NPR 17,000 to go.', '', '', ('Open money',))
    plan = pcard(chip('Accepted', 'green'), '3 Nov', 'Plan: wisdom tooth and fillings', '1 of 4 done. Extraction today; fillings 36 and 46 not booked.', '', '', ('Open plan',))
    agent = pcard(chip('Follow-up agent', 'agent'), 'yesterday', 'Confirmed today’s booking', 'From his WhatsApp reply “YES” at 9:15 am. The reminder was approved by Anita Karki.', '', '', ('Undo',))
    body = rec_head(OWN) + money + plan + agent
    return pboard('Patient record · Owner · Overview · Phone · P3 · changes', OWN, body, 'More', back='Search', back_title='Patient')


BOARDS = [('PhonePatPractitionerList', '', pr_list), ('PhonePatPractitionerRecord', '', pr_record), ('PhonePatPractitionerTimeline', '', pr_timeline),
          ('PhonePatPractitionerConfirm', '', pr_confirm_sheet), ('PhonePatOwnerRecord', '', own_record)]

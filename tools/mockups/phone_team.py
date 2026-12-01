# Phone Team (390 wide). Practitioner: "My work" from More (schedule, check in, leave, payslips). Owner: Team from More
# (who is in, leave to approve). Front desk has no phone boards yet (owner and practitioner first, DESIGN-DIRECTION §6).
from phone import *
from phone_money import ptile, row, lst
import team  # noqa: F401  (loads the shared icons)


def head(title, sub):
    return f'<div style="display: flex; flex-direction: column; gap: 4px"><h1 style="margin: 0; font-size: 24px; font-weight: 600">{title}</h1><p style="margin: 0; color: var(--text2); font-size: 14px">{sub}</p></div>'


def tabs(on, items):
    return ('<nav role="tablist" style="display: flex; gap: 20px; overflow: hidden; margin: 0 -16px; padding: 0 16px; border-bottom: 1px solid var(--line)">'
            + ''.join(f'<a href="#" role="tab" aria-selected="{"true" if t == on else "false"}" style="flex: 0 0 auto; height: 44px; display: inline-flex; align-items: center; text-decoration: none; font-weight: {600 if t == on else 500}; '
                      f'color: {"var(--text)" if t == on else "var(--text2)"}; border-bottom: 2px solid {"#1b1b1b" if t == on else "transparent"}">{t}</a>' for t in items) + '</nav>')


MINE = ['Week', 'Leave', 'Pay']


def day_row(d, v, tone='', sub=''):
    c = chip(v, tone) if tone else f'<span style="font-weight: 600">{v}</span>'
    s = f'<span style="display: block; color: var(--text2); font-size: 14px">{sub}</span>' if sub else ''
    return (f'<div style="display: flex; gap: 12px; align-items: center; padding: 12px 16px; min-height: 44px; border-top: 1px solid var(--line)">'
            f'<span style="flex: 0 0 116px; font-weight: 500">{d}</span><span style="flex: 1 1 auto">{c}{s}</span></div>')


def checkin_card(done=False):
    if done:
        return pcard(chip('Checked in', 'green'), '8:52 am', 'You\'re in at Lalitpur', 'Shift 9:00 am – 5:00 pm. 7 patients today, first at 9:30 am.', '', '', ('Check out',))
    return pcard(chip('Lalitpur'), '8:49 am', 'Your shift starts at 9:00 am', 'Check in when you reach the clinic. Your phone confirms you are at Lalitpur.', '', 'Check in', ())


def my_week(done=True):
    week = lst(day_row('Sun 22', '9:00 am – 5:00 pm') + day_row('Mon 23', '9:00 am – 5:00 pm') + day_row('Tue 24 · today', '9:00 am – 5:00 pm', 'green')
               + day_row('Wed 25', '9:00 am – 1:00 pm', '', 'Half day') + day_row('Thu 26', '9:00 am – 5:00 pm') + day_row('Fri 27', '9:00 am – 5:00 pm') + day_row('Sat 28', 'Day off', 'gray'))
    body = head('My work', 'Dr. Ritu Joshi · Lalitpur') + tabs('Week', MINE) + checkin_card(done) + section('This week', week, link('Ask for a change'))
    return pboard('My work · Practitioner · Week and check in · Phone · P3 · new', PRAC, body, 'More', back='More', back_title='My work')


def checkin_before():
    return my_week(False).replace('Week and check in · Phone', 'Before check-in · Phone')


def balances():
    def bar(label, left, total):
        used = total - left
        return (f'<div style="display: flex; flex-direction: column; gap: 6px"><div style="display: flex"><span style="flex: 1 1 auto">{label}</span><span><b>{left}</b> of {total} left</span></div>'
                f'<div role="progressbar" aria-valuenow="{used}" aria-valuemax="{total}" aria-label="{label} used" style="height: 8px; border-radius: 9999px; background: #e2e2e2; overflow: hidden"><div style="width: {int(used * 100 / total)}%; height: 100%; background: #1b1b1b"></div></div></div>')
    return (f'<div style="border-radius: 12px; border: 1px solid var(--line); background: var(--card); padding: 16px; display: flex; flex-direction: column; gap: 12px">'
            f'{bar("Annual leave", 12, 18)}{bar("Sick leave", 10, 12)}<span style="color: var(--text2); font-size: 14px">Year 2083/84, from 1 Shrawan</span></div>')


def my_leave():
    reqs = lst(row('', 'Annual · Mon 14 – Tue 15 Dec', '2 days · approved by Suresh Bhandari', '', chip('Approved', 'green'))
               + row('', 'Annual · Thu 1 Jan', '1 day · asked today 11:05 am', '', chip('Waiting', 'yellow'))
               + row('', 'Sick · Wed 15 Oct', '1 day · marked by Suresh Bhandari', '', chip('Taken', 'gray')))
    body = head('My work', 'Dr. Ritu Joshi · Lalitpur') + tabs('Leave', MINE) + balances() + pbtn('Request leave', 'primary', True) + section('Requests', reqs)
    return pboard('My work · Practitioner · Leave · Phone · P3 · new', PRAC, body, 'More', back='More', back_title='My work')


def seg(opts, on):
    return ('<div role="radiogroup" style="display: flex; gap: 2px; padding: 2px; border-radius: 10px; background: var(--neutral)">'
            + ''.join(f'<span role="radio" aria-checked="{"true" if o == on else "false"}" style="flex: 1 1 0; height: 40px; display: flex; align-items: center; justify-content: center; border-radius: 8px; font-weight: 500; '
                      f'background: {"var(--card)" if o == on else "transparent"}; box-shadow: {"0 1px 2px rgba(0,0,0,0.12)" if o == on else "none"}">{o}</span>' for o in opts) + '</div>')


def pfield(label, v):
    return (f'<label style="display: flex; flex-direction: column; gap: 6px"><span style="font-weight: 600">{label}</span>'
            f'<span style="min-height: 48px; box-sizing: border-box; display: flex; align-items: center; padding: 0 14px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16); background: var(--card)">{v}</span></label>')


def request_sheet():
    sh = (f'<div style="position: absolute; inset: 0; background: rgba(0,0,0,0.32); z-index: 10; display: flex; align-items: flex-end">'
          f'<div role="dialog" aria-modal="true" aria-labelledby="rq" style="width: 100%; box-sizing: border-box; padding: 8px 16px 32px; border-radius: 16px 16px 0 0; background: var(--card); display: flex; flex-direction: column; gap: 16px">'
          f'<div style="align-self: center; width: 40px; height: 4px; border-radius: 9999px; background: #c6c6c6"></div>'
          f'<h2 id="rq" style="margin: 0; font-size: 20px; font-weight: 600">Request leave</h2>'
          + seg(['Annual', 'Sick', 'Unpaid'], 'Annual')
          + f'<div style="display: flex; gap: 8px">{pfield("From", "Thu 1 Jan")}{pfield("To", "Thu 1 Jan")}</div>'
          + pfield('Note for Suresh', 'New year with family in Chitwan')
          + f'<div style="padding: 12px 14px; border-radius: 10px; background: var(--neutral); font-size: 15px">1 day. You\'ll have 11 of 18 left. 4 patients are booked with you that day; Suresh moves them if he approves.</div>'
          + f'{pbtn("Send request", "primary", True)}{pbtn("Cancel", "neutral", True)}</div></div>')
    body = head('My work', 'Dr. Ritu Joshi · Lalitpur') + tabs('Leave', MINE) + balances()
    return pboard('My work · Practitioner · Request leave (sheet) · Phone · P3 · new', PRAC, body, 'More', back='More', back_title='My work', cover=sh)


def my_pay():
    slips = lst(row('', 'Kartik 2083', 'Paid 1 Mangsir · final', 'NPR 1,12,450') + row('', 'Asoj 2083', 'Paid 1 Kartik · final', 'NPR 1,08,900') + row('', 'Bhadra 2083', 'Paid 1 Asoj · final', 'NPR 1,10,300'))
    last = (f'<div style="border-radius: 12px; border: 1px solid var(--line); background: var(--card); padding: 16px; display: flex; flex-direction: column; gap: 8px">'
            f'<div style="display: flex"><span style="flex: 1 1 auto; font-weight: 700; font-size: 17px">Kartik 2083</span>{chip("Final", "green")}</div>'
            + ''.join(f'<div style="display: flex; font-size: 15px"><span style="flex: 1 1 auto; color: var(--text2)">{a}</span><span>{b}</span></div>' for a, b in [('Salary', 'NPR 95,000'), ('Commission · 41 treatments', 'NPR 17,450'), ('Attendance deduction', 'NPR 0')])
            + '<div style="display: flex; font-weight: 700; border-top: 1px solid var(--line); padding-top: 8px"><span style="flex: 1 1 auto">Net pay</span><span>NPR 1,12,450</span></div>'
            f'<span style="color: var(--text2); font-size: 14px">SSF and TDS are not on this payslip yet. Ask the clinic\'s accountant.</span>{pbtn("Download PDF", "neutral", True)}</div>')
    body = head('My work', 'Dr. Ritu Joshi · Lalitpur') + tabs('Pay', MINE) + last + section('Earlier', slips)
    return pboard('My work · Practitioner · Payslips · Phone · P3 · new', PRAC, body, 'More', back='More', back_title='My work')


def owner_team():
    t = f'<div style="display: flex; gap: 8px">{ptile("Working now", "11", "of 13 due in")}{ptile("Off or on leave", "3", "1 sick today")}</div>'
    leave = pcard(chip('Leave request', 'yellow'), '10:40 am', 'Anita Karki · sick, from 2 pm today', 'Sarita Maharjan is off today, so the Lalitpur desk is empty 2–5 pm. Suresh Bhandari hasn\'t answered yet.', '', 'Open request', ('Call Suresh',))
    who = lst(row(avatar('KL', 32), 'Kabita Lama', 'Lalitpur · in at 10:14 am, 14 min late', '', chip('Late', 'yellow'))
              + row(avatar('BK', 32), 'Dr. Bishal Karki', 'Lalitpur · sick leave, today only · 4 patients moved', '', chip('Leave', 'yellow'))
              + row(avatar('RJ', 32), 'Dr. Ritu Joshi', 'Lalitpur · in at 8:52 am', '', chip('In', 'green'))
              + row(avatar('NB', 32), 'Dr. Nabin Bista', 'Baneshwor · due at 10:00 am, not in yet', '', chip('Not in', 'red')))
    body = head('Team', 'All branches · Tue 24 Nov · 11:20 am') + t + leave + section('Who is in', who, link('All 17'))
    return pboard('Team · Owner · Today · Phone · P3 · new', OWN, body, 'More', back='More', back_title='Team')


def owner_approve():
    rows = ''.join(f'<div style="display: flex; gap: 8px; padding: 10px 0; border-top: 1px solid var(--line); font-size: 15px"><span style="flex: 0 0 64px; color: var(--text2)">{t}</span><span style="flex: 1 1 auto">{p}<span style="display: block; color: var(--text2); font-size: 14px">{w}</span></span></div>'
                   for t, p, w in [('2:30 pm', 'Laxmi Ghimire · check-in at the desk', 'Suresh covers the desk'), ('4:00 pm', 'Kiran Basnet · payment due', 'Suresh covers the desk')])
    sh = (f'<div style="position: absolute; inset: 0; background: rgba(0,0,0,0.32); z-index: 10; display: flex; align-items: flex-end">'
          f'<div role="dialog" aria-modal="true" aria-labelledby="ap" style="width: 100%; box-sizing: border-box; padding: 8px 16px 32px; border-radius: 16px 16px 0 0; background: var(--card); display: flex; flex-direction: column; gap: 14px">'
          f'<div style="align-self: center; width: 40px; height: 4px; border-radius: 9999px; background: #c6c6c6"></div>'
          f'<h2 id="ap" style="margin: 0; font-size: 20px; font-weight: 600">Approve sick leave for Anita Karki?</h2>'
          f'<div style="color: var(--text2); font-size: 15px">Today from 2:00 pm (half day). 10½ of 12 sick days left after.</div>'
          f'<div><div style="font-weight: 600">Front desk from 2 to 5 pm</div>{rows}</div>'
          f'<label style="display: flex; gap: 12px; align-items: center; min-height: 44px"><span style="flex: 1 1 auto">Ask Suresh Bhandari to cover the desk</span>{switch(True, "Ask Suresh to cover")}</label>'
          f'{pbtn("Approve", "primary", True)}{pbtn("Decline", "neutral", True)}</div></div>')
    return pboard('Team · Owner · Approve leave (sheet) · Phone · P3 · new', OWN, owner_team_body(), 'More', back='More', back_title='Team', cover=sh)


def owner_team_body():
    t = f'<div style="display: flex; gap: 8px">{ptile("Working now", "11", "of 13 due in")}{ptile("Off or on leave", "3", "1 sick today")}</div>'
    return head('Team', 'All branches · Tue 24 Nov · 11:20 am') + t


from agents import switch  # noqa: E402

BOARDS = [('PhoneTeamMyWeek', '', my_week), ('PhoneTeamCheckIn', '', checkin_before), ('PhoneTeamMyLeave', '', my_leave), ('PhoneTeamRequest', '', request_sheet),
          ('PhoneTeamMyPay', '', my_pay), ('PhoneTeamOwner', '', owner_team), ('PhoneTeamOwnerApprove', '', owner_approve)]

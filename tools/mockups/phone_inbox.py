# Phone Inbox (owner and practitioner). The list and the thread are separate screens; the patient panel is a bottom sheet.
from phone import *


def ch_badge(ch):
    return f'<span style="color: var(--text2); font-size: 12px">{ch}</span>'


def prow(ini, name, time, preview, chips, ch, unread=False, dev=False, branch=None):
    f = "; font-family: 'Noto Sans Devanagari', 'Figtree', sans-serif" if dev else ''
    br = f' · {branch}' if branch else ''
    return (f'<a href="#" style="display: flex; gap: 12px; padding: 12px 16px; text-decoration: none; color: var(--text); border-top: 1px solid var(--line); min-height: 44px">'
            f'<span style="flex: 0 0 40px; height: 40px; border-radius: 9999px; background: #e2e2e2; display: flex; align-items: center; justify-content: center; font-weight: 600; font-size: 14px">{ini}</span>'
            f'<span style="flex: 1 1 auto; min-width: 0; display: flex; flex-direction: column; gap: 2px">'
            f'<span style="display: flex; align-items: baseline; gap: 8px"><span style="flex: 1 1 auto; min-width: 0; font-weight: {700 if unread else 600}; white-space: nowrap; overflow: hidden; text-overflow: ellipsis">{name}</span>'
            f'<span style="flex: 0 0 auto; color: var(--text2); font-size: 12px">{time}</span></span>'
            f'<span style="color: var(--text2); font-size: 15px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis{f}">{preview}</span>'
            f'<span style="display: flex; align-items: center; gap: 6px; flex-wrap: wrap; margin-top: 2px">{"".join(chips)}{ch_badge(ch + br)}</span></span></a>')


def pgroup(label, n):
    return f'<div style="padding: 14px 16px 6px; font-size: 14px; font-weight: 600; color: var(--text2)">{label} · {n}</div>'


def ptabs(items, sel):
    out = ''.join(f'<button type="button" aria-pressed="{"true" if t == sel else "false"}" style="flex: 0 0 auto; height: 36px; padding: 0 14px; border-radius: 9999px; border: {"0" if t == sel else "1px solid rgba(0,0,0,0.16)"}; '
                  f'background: {"#1b1b1b" if t == sel else "transparent"}; color: {"#ffffff" if t == sel else "var(--text)"}; font-size: 14px; font-weight: 500; white-space: nowrap">{t}</button>' for t in items)
    return f'<div style="display: flex; gap: 8px; overflow: hidden">{out}</div>'


def psearch(ph):
    return (f'<label style="display: flex; align-items: center; gap: 8px; height: 44px; box-sizing: border-box; padding: 0 12px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16); background: var(--card); color: var(--text2)">'
            f'{svg("search", 18, 1.8)}<span style="position: absolute; width: 1px; height: 1px; overflow: hidden; clip: rect(0 0 0 0)">{ph}</span><span style="color: #6a6a6a">{ph}</span></label>')


def listbox(rows):
    return f'<div style="margin: 0 -16px; background: var(--card); border-top: 1px solid var(--line); border-bottom: 1px solid var(--line)">{rows}</div>'


def inbox_head(tabs, sel, ph='Search patients and messages'):
    return (f'<div style="display: flex; flex-direction: column; gap: 12px"><h1 style="margin: 0; font-size: 24px; font-weight: 600">Inbox</h1>'
            f'{psearch(ph)}{ptabs(tabs, sel)}</div>')


# ---------------------------------------------------------------- thread parts

def bubble_in(text, meta, dev=False):
    f = "; font-family: 'Noto Sans Devanagari', 'Figtree', sans-serif; line-height: 1.6" if dev else ''
    return (f'<div style="align-self: flex-start; max-width: 82%; display: flex; flex-direction: column; gap: 4px"><div style="padding: 10px 14px; border-radius: 14px 14px 14px 4px; background: var(--card); border: 1px solid var(--line); font-size: 15px{f}">{text}</div>'
            f'<span style="font-size: 12px; color: var(--text2)">{meta}</span></div>')


def bubble_photo(meta):
    return (f'<div style="align-self: flex-start; display: flex; flex-direction: column; gap: 4px"><div role="img" aria-label="Photo from the patient: swollen left cheek" style="width: 180px; height: 130px; border-radius: 14px; background: #d9d9d9; display: flex; align-items: center; justify-content: center; color: #474747">{svg("image", 28, 1.6)}</div>'
            f'<span style="font-size: 12px; color: var(--text2)">{meta}</span></div>')


def bubble_out(text, who, meta, agent=False, extra=''):
    bg = 'var(--agent-muted)' if agent else '#e2e2e2'
    w = chip(who, 'agent') if agent else f'<span style="font-weight: 500; color: var(--text)">{who}</span>'
    return (f'<div style="align-self: flex-end; max-width: 82%; display: flex; flex-direction: column; align-items: flex-end; gap: 4px">'
            f'<div style="padding: 10px 14px; border-radius: 14px 14px 4px 14px; background: {bg}; font-size: 15px{extra}">{text}</div>'
            f'<span style="display: flex; align-items: center; gap: 6px; font-size: 12px; color: var(--text2)">{w}{meta}</span></div>')


def pevent(text, agent=False):
    ic = svg('spark', 14, 2) if agent else svg('user', 14, 1.8)
    return (f'<div style="align-self: center; display: flex; align-items: center; gap: 6px; padding: 4px 10px; border-radius: 9999px; background: {"var(--agent-muted)" if agent else "var(--neutral)"}; '
            f'color: {"var(--on-agent-muted)" if agent else "var(--text2)"}; font-size: 12px; text-align: center">{ic}<span>{text}</span></div>')


def pday(t):
    return f'<div style="align-self: center; font-size: 12px; font-weight: 600; color: var(--text2)">{t}</div>'


def thread_title(name, sub, right=''):
    return (f'<div style="display: flex; align-items: center; gap: 12px; margin: -16px -16px 0; padding: 10px 16px; background: var(--card); border-bottom: 1px solid var(--line)">'
            f'<button type="button" aria-label="Back to Inbox" style="flex: 0 0 44px; height: 44px; margin-left: -12px; border: 0; background: transparent; display: flex; align-items: center; justify-content: center">{svg("back", 22, 2)}</button>'
            f'<div style="flex: 1 1 auto; min-width: 0"><div style="font-weight: 600; font-size: 17px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis">{name}</div><div style="color: var(--text2); font-size: 12px">{sub}</div></div>'
            f'<button type="button" style="flex: 0 0 auto; height: 44px; padding: 0 12px; border-radius: 10px; border: 0; background: var(--neutral); font-weight: 500">Patient</button>{right}</div>')


def handoff_card(chips, time, title, text, primary, secondary=()):
    return pcard(chips, time, title, f'“{text}”', '', primary, secondary)


def pcomposer_locked(text, action=''):
    a = f'<div style="margin-top: 8px">{action}</div>' if action else ''
    return (f'<div style="margin: 0 -16px -24px; padding: 12px 16px 16px; background: var(--card); border-top: 1px solid var(--line)">'
            f'<div style="display: flex; gap: 8px; align-items: center; color: var(--text2); font-size: 14px">{svg("lock", 16, 1.8)}<span>{text}</span></div>{a}</div>')


def pcomposer(text, line):
    return (f'<div style="margin: 0 -16px -24px; padding: 12px 16px 16px; background: var(--card); border-top: 1px solid var(--line); display: flex; flex-direction: column; gap: 8px">'
            f'<div style="font-size: 12px; color: var(--text2)">{line}</div>'
            f'<div role="textbox" aria-multiline="true" aria-label="Reply" style="min-height: 120px; box-sizing: border-box; padding: 10px 12px; border-radius: 10px; border: 2px solid #1b1b1b; font-size: 16px; line-height: 1.5">{text}</div>'
            f'<div style="display: flex; gap: 8px; align-items: center">{pbtn("Template", "neutral", icon="template")}<span style="flex: 1 1 auto"></span>{pbtn("Send")}</div></div>')


def thread_body(items):
    return f'<div style="display: flex; flex-direction: column; gap: 12px; padding-top: 4px">{"".join(items)}</div>'


# ================================================================ PRACTITIONER

PR_TABS = ['My patients', 'Needs you 1', 'All channels']


def pr_rows(paused=False):
    rows = pgroup('Needs you', 2 if paused else 1)
    rows += prow('GA', 'Gita Adhikari', '8:31 am', 'Is this swelling normal after root canal?', [chip('Urgent', 'red'), chip('Clinical question', 'agent')], 'Messenger', unread=True)
    if paused:
        rows += prow('BG', 'Bimala Gurung', '9:10 am', 'Should I stop eating before the crown fitting?', [chip('Waiting since 9:10', 'yellow')], 'WhatsApp', unread=True)
    rows += pgroup('My patients · agent handling', 9)
    rows += prow('HK', 'Hari Prasad Koirala', '8:50 am', 'Agent: Your next visit is on 3 December at 11:00.', [chip('Follow-up agent', 'agent')], 'SMS')
    rows += prow('SM', 'Sabina Magar', '8:12 am', 'Agent: Please eat before you come at 3:15.', [chip('Follow-up agent', 'agent')], 'WhatsApp')
    rows += prow('AT', 'Asha Tamang', '7:45 am', 'ठिक छ, १० बजे आउँछु।', [chip('Follow-up agent', 'agent')], 'Viber', dev=True)
    rows += prow('SK', 'Suman Khadka', 'Yesterday', 'Agent: Your extraction is at 12:15 tomorrow.', [chip('Follow-up agent', 'agent')], 'SMS')
    return rows


def pr_list(state='normal'):
    ban = ''
    if state == 'paused':
        ban = pbanner('Agents are paused.', 'The AI service is not responding. Questions from your patients come straight to you.', 'Details')
    if state == 'normal' or state == 'paused':
        body = inbox_head(PR_TABS, 'My patients') + listbox(pr_rows(state == 'paused'))
    elif state == 'empty':
        body = (inbox_head(PR_TABS, 'My patients') + pcentre('check', 'green', 'No questions for you', 'When an agent hands off a clinical question from one of your patients, it appears here.')
                + listbox(pgroup('My patients · agent handling', 3)
                          + prow('HK', 'Hari Prasad Koirala', '8:50 am', 'Agent: Your next visit is on 3 December at 11:00.', [chip('Follow-up agent', 'agent')], 'SMS')
                          + prow('SM', 'Sabina Magar', '8:12 am', 'Agent: Please eat before you come at 3:15.', [chip('Follow-up agent', 'agent')], 'WhatsApp')
                          + prow('AT', 'Asha Tamang', '7:45 am', 'ठिक छ, १० बजे आउँछु।', [chip('Follow-up agent', 'agent')], 'Viber', dev=True)))
    elif state == 'loading':
        sk_rows = ''.join(f'<div style="display: flex; gap: 12px; padding: 12px 16px; border-top: 1px solid var(--line)">{psk(40, "40px", 9999)}<div style="flex: 1 1 auto; display: flex; flex-direction: column; gap: 8px">{psk(14, "50%")}{psk(12, "85%")}{psk(12, "40%")}</div></div>' for _ in range(6))
        body = inbox_head(PR_TABS, 'My patients') + f'<div aria-busy="true">{listbox(sk_rows)}</div>'
    elif state == 'error':
        body = inbox_head(PR_TABS, 'My patients') + pcentre('alert', 'red', 'Your conversations did not load', 'Nothing was lost. Messages from patients are still being received.', pbtn('Try again', 'neutral', True))
    st = {'normal': 'List', 'paused': 'Agents paused', 'empty': 'Empty', 'loading': 'Loading', 'error': 'Error'}[state]
    return pboard(f'Inbox · Practitioner · {st} · Phone · P2 · new', PRAC, body, 'Inbox', ban)


GITA = [pday('Today'),
        bubble_in('Doctor, my cheek is swollen since last night after the root canal. Is this normal?', '8:20 am · Messenger'),
        bubble_photo('8:21 am'),
        bubble_out('I am Bright Smile’s AI assistant, and I can’t answer medical questions. I have sent your message and photo to Dr. Joshi, who treated you. A doctor will reply here this morning. If it gets worse, please call the clinic on 01-5520000.',
                   'Front desk agent', '8:22 am · Read', agent=True),
        pevent('Handed off to Dr. Ritu Joshi · Clinical question · Urgent · 8:31 am', agent=True)]


def pr_thread(state='handoff'):
    head = thread_title('Gita Adhikari', 'Messenger · English · your patient')
    if state == 'handoff':
        card = handoff_card(chip('Urgent', 'red') + chip('Front desk agent handed off', 'agent'), '8:31 am', 'Gita asks if swelling after her root canal is normal',
                            'You started her root canal on Thursday. She says her cheek has been swollen since last night and sent a photo. I did not answer the clinical question. I told her a doctor will reply this morning.',
                            'Take over', ('Ask front desk to book',))
        body = head + thread_body(GITA + [card]) + pcomposer_locked('Take over to reply to Gita. Your reply is sent as Dr. Ritu Joshi.')
        st = 'Thread (hand-off)'
    else:
        reply = ('Gita, some swelling for two to three days after a root canal is common. Take paracetamol 500 mg if it hurts, and hold a cold pack outside the cheek for 10 minutes at a time. '
                 'If the swelling spreads to your eye or neck, or you have a fever, come in today. I have kept 12:45 free for you. — Dr. Joshi')
        body = head + thread_body(GITA + [pevent('Dr. Ritu Joshi took over · 8:40 am')]) + pcomposer(reply, 'Sending on Messenger as Dr. Ritu Joshi')
        st = 'Thread (taken over, replying)'
    return pboard(f'Inbox · Practitioner · {st} · Phone · P2 · new', PRAC, body, 'Inbox')


def sheet_patient():
    def kv(k, v):
        return f'<div style="display: flex; flex-direction: column; gap: 2px; padding: 10px 0; border-top: 1px solid var(--line)"><span style="color: var(--text2); font-size: 12px">{k}</span><span>{v}</span></div>'
    inner = (f'<div style="width: 40px; height: 4px; border-radius: 9999px; background: #c6c6c6; align-self: center"></div>'
             f'<div style="display: flex; align-items: center; gap: 12px"><span style="flex: 0 0 48px; height: 48px; border-radius: 9999px; background: #e2e2e2; display: flex; align-items: center; justify-content: center; font-weight: 600">GA</span>'
             f'<div style="flex: 1 1 auto"><div style="font-weight: 600; font-size: 17px">Gita Adhikari</div><div style="color: var(--text2); font-size: 14px">Female · 34 · your patient</div></div>'
             f'<button type="button" aria-label="Close" style="width: 44px; height: 44px; border: 0; background: transparent">{svg("x", 20, 2)}</button></div>'
             f'<div style="display: flex; gap: 8px">{pbtn("Call", "neutral", icon="phone")}{pbtn("Book", "neutral")}{pbtn("Open chart", "neutral")}</div>'
             + '<div>' + kv('Root canal', 'Tooth 36 · visit 1 on Thu 19 Nov · you')
             + kv('Last note', 'Access opened, canals cleaned and shaped, calcium hydroxide dressing, temporary filling')
             + kv('Next', 'Visit 2 · Thu 3 Dec, 11:00') + kv('Allergies and medicines', 'None recorded') + kv('You are free today', '12:45 · 4:30 pm') + '</div>'
             + link('Open full timeline'))
    cover = (f'<div style="position: absolute; inset: 0; background: rgba(0,0,0,0.32); display: flex; align-items: flex-end">'
             f'<div role="dialog" aria-modal="true" aria-label="Patient: Gita Adhikari" style="width: 100%; box-sizing: border-box; padding: 8px 16px 32px; border-radius: 16px 16px 0 0; background: var(--card); display: flex; flex-direction: column; gap: 12px; box-shadow: 0 -8px 32px rgba(0,0,0,0.18)">{inner}</div></div>')
    head = thread_title('Gita Adhikari', 'Messenger · English · your patient')
    body = head + thread_body(GITA) + pcomposer_locked('Take over to reply to Gita.')
    return pboard('Inbox · Practitioner · Patient sheet · Phone · P2 · new', PRAC, body, 'Inbox', cover=cover, h=844)


def pr_noperm():
    body = (thread_title('Conversation', 'Not your patient')
            + pcentre('lock', 'gray', 'This conversation is not with your patient', 'You can open conversations with patients you treat. If you need this one, ask the front desk or the manager to send it to you.',
                      pbtn('Back to my patients', 'neutral', True)))
    return pboard('Inbox · Practitioner · No permission · Phone · P2 · new', PRAC, body, 'Inbox')


# ================================================================ OWNER

OW_TABS = ['Needs a person 9', 'All', 'Agent handling', 'Mine']
NEEDS = chip('Needs a person', 'yellow')
HO = chip('Agent handed off', 'agent')


def ow_rows(paused=False):
    if paused:
        r = pgroup('Needs a person', 16)
        r += prow('SL', 'Sarita Lama', '9:02 am', '५ बजे ठिक छ।', [chip('Waiting since 9:02', 'yellow')], 'WhatsApp', unread=True, dev=True, branch='Lalitpur')
        r += prow('MT', 'Manoj Thapa', '8:59 am', 'Is Dr. Pandey in on Tuesday?', [chip('Waiting since 8:59', 'yellow')], 'Viber', unread=True, branch='Baneshwor')
        r += prow('NK', 'Nirmala KC', '9:20 am', 'Thank you. Next Friday morning is good.', [chip('Kamala')], 'Viber', branch='Baneshwor')
        r += prow('MS', 'Maya Shrestha', '8:14 am', 'It is still bleeding, I am worried', [chip('Urgent', 'red'), chip('Anita')], 'WhatsApp', branch='Lalitpur')
        return r
    r = pgroup('Needs a person', 9)
    r += prow('MS', 'Maya Shrestha', '8:14 am', 'It is still bleeding, I am worried', [chip('Urgent', 'red'), chip('Anita')], 'WhatsApp', branch='Lalitpur')
    r += prow('NK', 'Nirmala KC', '8:40 am', 'I waited 50 minutes yesterday. Not happy.', [chip('Complaint', 'yellow'), chip('Kamala')], 'Viber', branch='Baneshwor')
    r += prow('BT', 'Bikash Thapa', '7:55 am', 'Ok, waiting for your reply.', [NEEDS, chip('Suresh')], 'Viber', branch='Lalitpur')
    r += prow('PS', 'Prabin Shahi', '7:30 am', 'Can I get my X-ray on email?', [NEEDS, HO], 'Messenger', branch='Baneshwor')
    r += pgroup('Agent handling', 41)
    r += prow('SL', 'Sarita Lama', '9:02 am', '५ बजे ठिक छ।', [chip('Front desk agent', 'agent')], 'WhatsApp', dev=True, branch='Lalitpur')
    r += prow('MT', 'Manoj Thapa', '8:55 am', 'Agent: You are booked for Tuesday at 2:00.', [chip('Front desk agent', 'agent')], 'Viber', branch='Baneshwor')
    return r


def ow_list(state='normal'):
    ban = ''
    if state == 'paused':
        ban = pbanner('Agents are paused.', 'The AI budget for November is used up. 16 conversations are waiting for staff.', 'Raise budget')
    if state in ('normal', 'paused'):
        body = inbox_head(OW_TABS, 'Needs a person 9' if state == 'normal' else 'Needs a person 9') + listbox(ow_rows(state == 'paused'))
    elif state == 'empty':
        steps = ''.join(f'<div style="display: flex; align-items: center; gap: 12px; padding: 12px 0; border-top: 1px solid var(--line)"><div style="flex: 1 1 auto"><div style="font-weight: 600">{n}</div>'
                        f'<div style="color: var(--text2); font-size: 14px">{d}</div></div>{svg("chev", 18, 2)}</div>'
                        for n, d in (('SMS', 'Works on every phone. Needed for reminders.'), ('WhatsApp', 'Needs a WhatsApp Business number for the clinic.'),
                                     ('Viber', 'Needs a Viber business account.'), ('Messenger', 'Connects the clinic’s Facebook page.')))
        body = (f'<h1 style="margin: 0; font-size: 24px; font-weight: 600">Inbox</h1>'
                + f'<div style="border-radius: 12px; border: 1px solid var(--line); background: var(--card); padding: 16px; display: flex; flex-direction: column; gap: 8px">'
                  f'<h2 style="margin: 0; font-size: 20px; font-weight: 600">Ask for a channel to start</h2><p style="margin: 0; color: var(--text2); font-size: 15px">Patients’ messages, your replies and the agents’ replies all land here. Zunkiree connects each channel for you.</p>{steps}'
                  f'{pbtn("Ask for SMS", "primary", True)}</div>')
    elif state == 'loading':
        sk_rows = ''.join(f'<div style="display: flex; gap: 12px; padding: 12px 16px; border-top: 1px solid var(--line)">{psk(40, "40px", 9999)}<div style="flex: 1 1 auto; display: flex; flex-direction: column; gap: 8px">{psk(14, "50%")}{psk(12, "85%")}{psk(12, "40%")}</div></div>' for _ in range(6))
        body = inbox_head(OW_TABS, 'Needs a person 9') + f'<div aria-busy="true">{listbox(sk_rows)}</div>'
    st = {'normal': 'List', 'paused': 'Agents paused', 'empty': 'Empty (first day)', 'loading': 'Loading'}[state]
    return pboard(f'Inbox · Owner · {st} · Phone · P2 · new', OWN, body, 'Inbox', ban)


NIRMALA = [pday('Today'),
           bubble_in('I waited 50 minutes yesterday for my 2 pm cleaning. Nobody told me anything. Not happy.', '8:40 am · Viber'),
           bubble_out('I am sorry about the wait, Nirmala ji. I am Bright Smile’s AI assistant. I have passed this to the Baneshwor manager, who will reply to you today.', 'Front desk agent', '8:41 am · Read', agent=True),
           pevent('Handed off to Kamala Shrestha · Complaint · 8:41 am', agent=True),
           pevent('Kamala Shrestha took over · 9:05 am'),
           bubble_out('Namaste Nirmala ji, I am Kamala, the manager at Baneshwor. You are right, and I am sorry. The case before yours ran over and we should have told you. Your next cleaning is free. When would you like to come?', 'Kamala Shrestha', '9:12 am · Read'),
           bubble_in('Thank you. Next Friday morning is good.', '9:20 am')]


def ow_thread(state='normal'):
    head = thread_title('Nirmala KC', 'Viber · Baneshwor · Kamala Shrestha is handling')
    items = list(NIRMALA)
    if state == 'error':
        items.append(bubble_out('Great, I have booked you for Friday 27 Nov at 10:00 with Dr. Pandey. It is on us. See you then.', 'Kamala Shrestha', '9:31 am', extra='; border: 1px dashed #76000c'))
        items.append(f'<div style="align-self: flex-end; display: flex; flex-direction: column; align-items: flex-end; gap: 8px"><div style="display: flex; align-items: center; gap: 6px; font-size: 12px; color: #76000c">{chip("Not delivered", "red")}Viber did not accept it · 9:31 am</div>'
                     f'<div style="display: flex; gap: 8px">{pbtn("Retry", "neutral")}{pbtn("Send by SMS", "plain")}</div></div>')
    body = head + thread_body(items) + pcomposer_locked('Kamala Shrestha is handling this conversation. You can read it, or take over.', pbtn('Take over', 'neutral', True))
    st = 'Thread (staff handling)' if state == 'normal' else 'Error (not delivered)'
    return pboard(f'Inbox · Owner · {st} · Phone · P2 · new', OWN, body, 'Inbox')


BOARDS = [
    ('PhoneInboxPractitionerList', '', lambda: pr_list()), ('PhoneInboxPractitionerThread', '', lambda: pr_thread()),
    ('PhoneInboxPractitionerReply', '', lambda: pr_thread('reply')), ('PhoneInboxPractitionerSheet', '', sheet_patient),
    ('PhoneInboxPractitionerEmpty', '', lambda: pr_list('empty')), ('PhoneInboxPractitionerLoading', '', lambda: pr_list('loading')),
    ('PhoneInboxPractitionerError', '', lambda: pr_list('error')), ('PhoneInboxPractitionerPaused', '', lambda: pr_list('paused')),
    ('PhoneInboxPractitionerNoPermission', '', pr_noperm),
    ('PhoneInboxOwnerList', '', lambda: ow_list()), ('PhoneInboxOwnerThread', '', lambda: ow_thread()), ('PhoneInboxOwnerError', '', lambda: ow_thread('error')),
    ('PhoneInboxOwnerEmpty', '', lambda: ow_list('empty')), ('PhoneInboxOwnerLoading', '', lambda: ow_list('loading')), ('PhoneInboxOwnerPaused', '', lambda: ow_list('paused')),
]

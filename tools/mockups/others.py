import re
from kit import *
import fd

NEEDS = fd.NEEDS
HO = fd.HO


# ================================================================ practitioner (Dr. Ritu Joshi)
PR = 'practitioner'


def pr_list(sel='gita', paused=False):
    rows = [group('Needs you', 1 if not paused else 2),
            conv('GA', 'Gita Adhikari', '8:31 am', 'Is this swelling normal after root canal?', [chip('Urgent', 'red'), chip('Clinical question', 'agent')], 'Messenger', selected=sel == 'gita')]
    if paused:
        rows.append(conv('BG', 'Bimala Gurung', '9:10 am', 'Should I stop eating before the crown fitting?', [chip('Waiting since 9:10', 'yellow')], 'WhatsApp', unread=True))
    rows += [group('My patients · agent handling', 9),
             conv('HK', 'Hari Prasad Koirala', '8:50 am', 'Agent: Your next visit is on 3 December at 11:00.', [chip('Follow-up agent', 'agent')], 'SMS'),
             conv('SM', 'Sabina Magar', '8:12 am', 'Agent: Please eat before you come at 3:15.', [chip('Follow-up agent', 'agent')], 'WhatsApp'),
             conv('AT', 'Asha Tamang', '7:45 am', 'ठिक छ, १० बजे आउँछु।', [chip('Follow-up agent', 'agent')], 'Viber', dev=True),
             conv('SK', 'Suman Khadka', 'Yesterday', 'Agent: Your extraction is at 12:15 tomorrow.', [chip('Follow-up agent', 'agent')], 'SMS'),
             conv('RS', 'Rohit Shrestha', 'Yesterday', 'Thank you doctor.', [chip('Follow-up agent', 'agent')], 'WhatsApp')]
    return list_pane(''.join(rows), selected_tab='mine', needs=1 if not paused else 2, mine_label='My patients', show_new=False).replace('>Needs a person <span', '>Needs you <span')


def gita_panel():
    return panel('GA', 'Gita Adhikari', 'Female · 34 · your patient',
                 btn('Open chart', 'neutral', 32) + btn('Book', 'neutral', 32) + btn('Call', 'neutral', 32, 'phone'),
                 [sec('Treatment', [kv('Root canal', 'Tooth 36 · visit 1 on Thu 19 Nov · you'), kv('Last note', 'Access opened, canals cleaned and shaped, calcium hydroxide dressing, temporary filling'), kv('Next', 'Visit 2 · Thu 3 Dec, 11:00')]),
                  sec('Alerts', [kv('Allergies', 'None recorded'), kv('Medicines', 'None recorded')]),
                  sec('Free today', [kv('You', '12:45 · 4:30 pm')])],
                 link='Open full timeline')


def gita_msgs(tail, reply=None):
    m = [day('Today'),
         msg_in('Doctor, my cheek is swollen since last night after the root canal. Is this normal?', '8:20 am'),
         msg_photo('8:21 am'),
         msg_agent('I am Bright Smile’s AI assistant, and I can’t answer medical questions. I have sent your message and photo to Dr. Joshi, who treated you. A doctor will reply here this morning. If it gets worse, please call the clinic on 01-5520000.', 'Front desk agent', '8:22 am · Read'),
         event('Front desk agent handed off to Dr. Ritu Joshi · Clinical question · Urgent · 8:31 am', agent=True)]
    return m + tail


def gita_card(actions=None):
    if actions is None:
        actions = btn('Take over') + btn('Ask front desk to book', 'neutral')
    return card(chip('Urgent', 'red') + chip('Front desk agent handed off', 'agent') + small('Clinical question') + meta_time('8:31 am'),
                'Gita Adhikari asks if swelling after her root canal is normal',
                p2('You started her root canal on Thursday. She says her cheek has been swollen since last night and sent a photo. I did not answer the clinical question. I told her a doctor will reply this morning.'),
                actions)


def pr_header(extra=None):
    return thread_header('Gita Adhikari', 'Messenger · English',
                         (extra if extra is not None else chip('Needs you', 'yellow')) + iconbtn('more', 'More actions'))


def pr_normal():
    t = thread_pane(pr_header(), messages(gita_msgs([gita_card()])), composer_locked('Take over to reply to Gita. Your reply is sent as Dr. Ritu Joshi.'))
    return board('Inbox · Practitioner · Normal · P2 · new', PR, 1, pr_list() + t + gita_panel())


def pr_empty():
    body = (group('Needs you', 0) +
            f'<div style="margin: 4px 16px 8px; padding: 20px; border-radius: 12px; border: 1px solid var(--line); text-align: center; display: flex; flex-direction: column; gap: 6px; align-items: center">'
            f'<div style="width: 36px; height: 36px; border-radius: 9999px; background: #bce0bb; color: #00490b; display: flex; align-items: center; justify-content: center">{svg("check", 18, 2)}</div>'
            f'<div style="font-weight: 600">No questions for you</div><div style="color: var(--text2); font-size: 12px">When an agent hands off a clinical question from one of your patients, it appears here.</div></div>' +
            group('My patients · agent handling', 3) +
            conv('HK', 'Hari Prasad Koirala', '8:50 am', 'Agent: Your next visit is on 3 December at 11:00.', [chip('Follow-up agent', 'agent')], 'SMS') +
            conv('SM', 'Sabina Magar', '8:12 am', 'Agent: Please eat before you come at 3:15.', [chip('Follow-up agent', 'agent')], 'WhatsApp') +
            conv('AT', 'Asha Tamang', '7:45 am', 'ठिक छ, १० बजे आउँछु।', [chip('Follow-up agent', 'agent')], 'Viber', dev=True))
    t = blank_thread(centre('inbox', 'gray', 'No conversation open', 'You see conversations with your own patients. Agents handle routine messages and send clinical questions to you.'))
    return board('Inbox · Practitioner · Empty · P2 · new', PR, 0, list_pane(body, selected_tab='mine', needs=0, mine_label='My patients', show_new=False).replace('>Needs a person <span', '>Needs you <span') + t)


def pr_loading():
    return fd.loading(PR, 1, 'Inbox · Practitioner · Loading · P2 · new', needs=1, mine='My patients', show_new=False, tab='mine').replace('>Needs a person <span', '>Needs you <span')


def pr_error():
    err = (f'<aside aria-label="Patient" style="flex: 0 0 312px; box-sizing: border-box; background: var(--card); border-left: 1px solid var(--line); display: flex; align-items: center">'
           + centre('alert', 'red', 'Gita’s details did not load', 'Her chart is safe. You can still read and answer the conversation.', btn('Try again', 'neutral') + btn('Open chart', 'plain'))
           + '</aside>')
    t = thread_pane(pr_header(), messages(gita_msgs([gita_card()])), composer_locked('Take over to reply to Gita. Your reply is sent as Dr. Ritu Joshi.'))
    return board('Inbox · Practitioner · Error · P2 · new', PR, 1, pr_list() + t + err)


def pr_paused():
    top = banner('Agents are paused.', 'The AI service is not responding. Questions from your patients come straight to you. Reply here.', 'Details')
    reply = ('Gita, some swelling for two to three days after a root canal is common. Take paracetamol 500 mg if it hurts, and hold a cold pack outside the cheek for 10 minutes at a time. '
             'If the swelling spreads to your eye or neck, or you have a fever, come in today. I have kept 12:45 free for you. — Dr. Joshi')
    t = thread_pane(pr_header(chip('Waiting for you', 'yellow')), messages(gita_msgs([])),
                    composer(text=reply, channel_line='Sending on Messenger as Dr. Ritu Joshi'))
    return board('Inbox · Practitioner · Agents paused · P2 · new', PR, 2, pr_list(paused=True) + t + gita_panel(), top)


def pr_noperm():
    lst = pr_list(sel=None)
    inner = (f'<div style="margin: 0 24px; border-radius: 12px; border: 1px solid var(--line); background: var(--card)">'
             + centre('lock', 'gray', 'This conversation is not with your patient',
                      'You can open conversations with patients you treat. If you need this one, ask the front desk or the manager to send it to you.',
                      btn('Back to my patients', 'neutral'))
             + '</div>')
    return board('Inbox · Practitioner · No permission · P2 · new', PR, 1, lst + blank_thread(inner))


# ================================================================ manager (Suresh Bhandari)
MG = 'manager'


def mg_list(sel='bikash', variant='normal'):
    rows = [group('Assigned to you', 2),
            conv('BT', 'Bikash Thapa', '7:55 am', 'Ok, waiting for your reply.', [NEEDS, chip('From Anita')], 'Viber', selected=sel == 'bikash', unread=sel != 'bikash'),
            conv('RA', 'Ramesh Adhikari', '7:12 am', 'Why is my bill 12,000? I paid 5,000 already', [NEEDS, chip('From Anita')], 'WhatsApp', unread=True),
            group('Needs a person', 4),
            conv('MS', 'Maya Shrestha', '8:14 am', 'It is still bleeding, I am worried', [chip('Urgent', 'red'), chip('Anita is handling')], 'WhatsApp', selected=sel == 'maya'),
            conv('KB', 'Kiran Basnet', '7:40 am', 'Can I come next week instead? Monday morning', [NEEDS, HO], 'SMS'),
            conv('', '+977 980-5512345', 'Yesterday', 'मेरो छोराको दाँत दुख्यो, आज आउन मिल्छ?', [NEEDS, chip('No patient match')], 'SMS', unknown=True, dev=True),
            conv('PL', 'Pooja Lama', 'Yesterday', 'Does my office health insurance cover braces?', [NEEDS, HO], 'Messenger')]
    return list_pane(''.join(rows), needs=6, mine_label='Mine 2')


def mg_bikash_panel():
    return panel('BT', 'Bikash Thapa', 'Male · 42 · patient since March 2024',
                 btn('Book', 'neutral', 32) + btn('Take payment', 'neutral', 32) + btn('Call', 'neutral', 32, 'phone'),
                 [sec('Family', [kv('Son', 'Aarav Thapa, 14 · no visits yet')]),
                  sec('Prices and limits', [kv('Braces', 'Metal, NPR 85,000'), kv('10% off', 'NPR 76,500 · saves NPR 8,500'), kv('Your limit', 'Up to 15% · logged with your name')]),
                  sec('Payment history', [kv('Paid so far', 'NPR 4,500 over 2 visits · always on time')]),
                  sec('Messages allowed', [consent('Viber', 'green', 'Allowed'), consent('SMS', 'green', 'Allowed')])])


def mg_normal():
    h = thread_header('Bikash Thapa', fd.BIKASH_SUB, NEEDS + btn('Assign', 'neutral', 32, 'user') + iconbtn('more', 'More actions'))
    c = fd.handoff_bikash(btn('Take over') + btn('Open patient', 'neutral'), extra_head=chip('Assigned by Anita'))
    c = c.replace('</h3>', '</h3>' + f'<p style="margin: 0; font-size: 12px; color: var(--text2)">Anita: “He is a regular. Can you decide on the discount?” · 8:20 am</p>', 1)
    t = thread_pane(h, messages(fd.bikash_msgs([c])), composer_locked('Take over to reply. Anita assigned this to you.'))
    return board('Inbox · Manager · Normal · P2 · new', MG, 6, mg_list() + t + mg_bikash_panel())


def mg_empty():
    body = (group('Assigned to you', 0) + group('Needs a person', 0) +
            f'<div style="margin: 4px 16px 8px; padding: 20px; border-radius: 12px; border: 1px solid var(--line); text-align: center; display: flex; flex-direction: column; gap: 6px; align-items: center">'
            f'<div style="width: 36px; height: 36px; border-radius: 9999px; background: #bce0bb; color: #00490b; display: flex; align-items: center; justify-content: center">{svg("check", 18, 2)}</div>'
            f'<div style="font-weight: 600">Nothing needs a person at Lalitpur</div><div style="color: var(--text2); font-size: 12px">Agents handled 41 conversations today. Anita and Ritu have nothing waiting either.</div></div>' +
            group('Agent handling', 4) +
            conv('SL', 'Sarita Lama', '9:02 am', '५ बजे ठिक छ।', [chip('Front desk agent', 'agent')], 'WhatsApp', dev=True) +
            conv('HK', 'Hari Prasad Koirala', '8:50 am', 'Agent: Your next visit is on 3 December at 11:00.', [chip('Follow-up agent', 'agent')], 'SMS') +
            conv('NP', 'Nisha Pradhan', '8:31 am', 'Thank you, see you at 11:30.', [chip('Follow-up agent', 'agent')], 'WhatsApp') +
            conv('RS', 'Rajan Shakya', '8:05 am', 'Agent: You are confirmed for 9:30 today with Dr. Sharma.', [chip('Follow-up agent', 'agent')], 'SMS'))
    t = blank_thread(centre('inbox', 'gray', 'No conversation open', 'Pick a conversation to read it. You can take over any conversation at your branch.'))
    return board('Inbox · Manager · Empty · P2 · new', MG, 0, list_pane(body, needs=0, mine_label='Mine') + t)


def mg_loading():
    return fd.loading(MG, 6, 'Inbox · Manager · Loading · P2 · new', mine='Mine 2')


def mg_error():
    body = (f'<div style="margin: 8px 16px; border-radius: 12px; border: 1px solid var(--line)">'
            + centre('alert', 'red', 'Conversations did not load', 'Messages still arrive and agents keep working. This is a connection problem on our side.', btn('Try again', 'neutral'))
            + '</div>')
    lst = list_pane(body, needs='–', mine_label='Mine')
    t = blank_thread(centre('inbox', 'gray', 'No conversation open', 'Urgent hand-offs still reach you on Home and by notification while the list is down.', btn('Open Home', 'neutral')))
    return board('Inbox · Manager · Error · P2 · new', MG, 6, lst + t)


def mg_paused():
    top = banner('Agents are paused.', 'The AI budget for November is used up. Reminders on fixed templates still send. 16 conversations are waiting for staff.', 'Ask Dr. Sharma to raise it')
    rows = [group('Needs a person', 16),
            conv('SL', 'Sarita Lama', '9:02 am', '५ बजे ठिक छ।', [chip('Waiting since 9:02', 'yellow')], 'WhatsApp', dev=True, unread=True),
            conv('DR', 'Dipesh Rai', '8:58 am', 'What time do you open on Sunday?', [chip('Waiting since 8:58', 'yellow')], 'Viber', unread=True),
            conv('BT', 'Bikash Thapa', '7:55 am', 'Ok, waiting for your reply.', [chip('You are handling'), chip('From Anita')], 'Viber', selected=True),
            conv('MS', 'Maya Shrestha', '8:14 am', 'It is still bleeding, I am worried', [chip('Urgent', 'red'), chip('Anita is handling')], 'WhatsApp'),
            conv('LT', 'Laxmi Tamang', '8:47 am', 'Can I pay by Fonepay at the counter?', [chip('Waiting since 8:47', 'yellow')], 'WhatsApp', unread=True),
            conv('KB', 'Kiran Basnet', '7:40 am', 'Can I come next week instead? Monday morning', [NEEDS, HO], 'SMS')]
    lst = list_pane(''.join(rows), needs=16, mine_label='Mine 2')
    h = thread_header('Bikash Thapa', fd.BIKASH_SUB, chip('Suresh Bhandari is handling') + btn('Hand back', 'neutral', 32, 'handback', disabled=True))
    tail = [event('Suresh Bhandari took over · 9:15 am', 'user')]
    reply = 'Namaste Bikash ji, this is Suresh, the manager at Bright Smile Lalitpur. If you pay the full NPR 85,000 at the start, we can give 10% off, so you pay NPR 76,500. Shall I book Aarav’s consultation for Monday at 4:00 pm?'
    t = thread_pane(h, messages(fd.bikash_msgs(tail)), composer(text=reply, channel_line='Sending on Viber as Suresh Bhandari'))
    return board('Inbox · Manager · Agents paused · P2 · new', MG, 16, lst + t + mg_bikash_panel(), top)


def mg_assign():
    h = thread_header('Maya Shrestha', 'WhatsApp · +977 980-1122334 · Nepali', chip('Anita Karki is handling') + btn('Assign', 'neutral', 32, 'user') + iconbtn('more', 'More actions'))
    msgs = messages([day('Today'),
                     msg_in('रगत अझै आइरहेको छ, मलाई डर लाग्यो।', '8:12 am', dev=True),
                     msg_agent('म Bright Smile को AI सहायक हुँ। म स्वास्थ्य सल्लाह दिन सक्दिनँ। क्लिनिकबाट कसैले आज बिहान तपाईंलाई फोन गर्नुहुनेछ।', 'Follow-up agent', '8:13 am · Read', dev=True),
                     event('Follow-up agent handed off as urgent · also sent to Dr. Sharma · 8:14 am', agent=True),
                     event('Anita Karki took over · 8:20 am', 'user'),
                     event('Anita Karki called Maya · 4 min · 8:22 am', 'phone'),
                     msg_person('नमस्ते माया जी, Dr. Sharma ले आज बिहान १०:३० मा तपाईंलाई हेर्न सक्नुहुन्छ। आउन मिल्छ? — Bright Smile', 'Anita Karki', '8:26 am · Read · template', dev=True),
                     msg_in('हुन्छ, आउँछु।', '8:29 am', dev=True)])

    def person(ini, name, role, load, sel=False, note=''):
        bg = 'var(--neutral)' if sel else 'transparent'
        n = f'<div style="color: var(--text2); font-size: 12px">{note}</div>' if note else ''
        return (f'<div role="option" aria-selected="{"true" if sel else "false"}" style="display: flex; align-items: center; gap: 10px; padding: 8px 10px; border-radius: 10px; background: {bg}">{avatar(ini, 28)}'
                f'<div style="flex: 1 1 auto; min-width: 0"><div style="font-weight: 500">{name}</div><div style="color: var(--text2); font-size: 12px">{role}</div>{n}</div>'
                f'<span style="color: var(--text2); font-size: 12px; white-space: nowrap">{load}</span></div>')
    menu = (f'<div role="listbox" aria-label="Assign to" style="position: absolute; right: 56px; top: 60px; width: 340px; padding: 8px; border-radius: 12px; background: var(--card); border: 1px solid var(--line); box-shadow: 0 2px 4px rgba(0,0,0,0.05), 0 4px 8px rgba(0,0,0,0.10); display: flex; flex-direction: column; gap: 2px">'
            f'<div style="padding: 6px 10px; font-size: 12px; color: var(--text2)">Assign to · Lalitpur branch</div>'
            + person('AS', 'Dr. Anil Sharma', 'Owner, treats patients · did Maya’s extraction', '3 open', True)
            + person('RJ', 'Dr. Ritu Joshi', 'Practitioner', '1 open')
            + person('AK', 'Anita Karki', 'Front desk · handling now', '5 open')
            + person('SB', 'Suresh Bhandari', 'You', '2 open')
            + f'<div style="padding: 8px 10px 4px; border-top: 1px solid var(--line); margin-top: 4px; font-size: 12px; color: var(--text2)">The person you pick is told on Home and by notification. Maya sees no change.</div></div>')
    t = thread_pane(h, msgs, composer_locked('Anita Karki is handling this conversation. Take it over or assign it.', btn('Take over', 'neutral')), menu)
    pnl = panel('MS', 'Maya Shrestha', 'Female · 36 · patient since January 2025',
                btn('Book', 'neutral', 32) + btn('Call', 'neutral', 32, 'phone'),
                [sec('Alerts', [kv('Medical', chip('On blood thinners', 'red'))]),
                 sec('Visits', [kv('Last', 'Extraction, lower left molar · Thu 19 Nov · Dr. Sharma'), kv('Next', 'Check · today 10:30 · Dr. Sharma')]),
                 sec('Messages allowed', [consent('WhatsApp', 'green', 'Allowed'), consent('SMS', 'green', 'Allowed')])])
    return board('Inbox · Manager · Assign · P2 · new', MG, 6, mg_list('maya') + t + pnl)


# ================================================================ owner (Dr. Anil Sharma, all branches)
OW = 'owner'


def ow_list(sel='nirmala'):
    rows = [group('Needs a person', 9),
            conv('MS', 'Maya Shrestha', '8:14 am', 'It is still bleeding, I am worried', [chip('Urgent', 'red'), chip('Anita')], 'WhatsApp', branch='Lalitpur'),
            conv('NK', 'Nirmala KC', '8:40 am', 'I waited 50 minutes yesterday. Not happy.', [chip('Complaint', 'yellow'), chip('Kamala')], 'Viber', branch='Baneshwor', selected=sel == 'nirmala'),
            conv('BT', 'Bikash Thapa', '7:55 am', 'Ok, waiting for your reply.', [NEEDS, chip('Suresh')], 'Viber', branch='Lalitpur'),
            conv('PS', 'Prabin Shahi', '7:30 am', 'Can I get my X-ray on email?', [NEEDS, HO], 'Messenger', branch='Baneshwor'),
            conv('KB', 'Kiran Basnet', '7:40 am', 'Can I come next week instead? Monday morning', [NEEDS, HO], 'SMS', branch='Lalitpur'),
            group('Agent handling', 41),
            conv('SL', 'Sarita Lama', '9:02 am', '५ बजे ठिक छ।', [chip('Front desk agent', 'agent')], 'WhatsApp', branch='Lalitpur', dev=True),
            conv('MT', 'Manoj Thapa', '8:55 am', 'Agent: You are booked for Tuesday at 2:00.', [chip('Front desk agent', 'agent')], 'Viber', branch='Baneshwor')]
    return list_pane(''.join(rows), needs=9, filter_label='All branches')


def nirmala_panel(extra=None):
    return panel('NK', 'Nirmala KC', 'Female · 47 · Baneshwor · since 2021',
                 btn('Book', 'neutral', 32) + btn('Call', 'neutral', 32, 'phone'),
                 extra or [sec('Yesterday’s visit', [kv('Booked', 'Scaling · 2:00 pm · Dr. Pandey · Chair 2'), kv('Seen at', '2:50 pm · the 1:15 root canal ran over'), kv('Paid', 'NPR 2,500')]),
                           sec('History', [kv('Visits', '14 since 2021 · no missed visits'), kv('Complaints', 'None before')]),
                           sec('Messages allowed', [consent('Viber', 'green', 'Allowed'), consent('SMS', 'green', 'Allowed')])])


def nirmala_msgs(tail):
    return [day('Today'),
            msg_in('I waited 50 minutes yesterday for my 2 pm cleaning. Nobody told me anything. Not happy.', '8:40 am'),
            msg_agent('I am sorry about the wait, Nirmala ji. I am Bright Smile’s AI assistant. I have passed this to the Baneshwor manager, who will reply to you today.', 'Front desk agent', '8:41 am · Read'),
            event('Front desk agent handed off to Kamala Shrestha · Complaint · 8:41 am', agent=True),
            event('Kamala Shrestha took over · 9:05 am', 'user'),
            msg_person('Namaste Nirmala ji, I am Kamala, the manager at Baneshwor. You are right, and I am sorry. The case before yours ran over and we should have told you. Your next cleaning is free. When would you like to come?', 'Kamala Shrestha', '9:12 am · Read'),
            msg_in('Thank you. Next Friday morning is good.', '9:20 am')] + tail


def ow_normal():
    h = thread_header('Nirmala KC', 'Viber · Baneshwor branch · English', chip('Kamala Shrestha is handling') + btn('Take over', 'neutral', 32) + iconbtn('more', 'More actions'))
    t = thread_pane(h, messages(nirmala_msgs([])), composer_locked('Kamala Shrestha is handling this conversation. You can read it, or take over.'))
    return board('Inbox · Owner · Normal · P2 · new', OW, 9, ow_list() + t + nirmala_panel())


def ow_empty():
    body = (f'<div style="margin: 8px 16px; padding: 20px; border-radius: 12px; border: 1px solid var(--line); text-align: center; display: flex; flex-direction: column; gap: 6px; align-items: center">'
            f'<div style="font-weight: 600">No conversations yet</div><div style="color: var(--text2); font-size: 12px">Messages from patients appear here once a channel is connected.</div></div>')
    lst = list_pane(body, needs=0, filter_label='All branches', show_new=False)

    def step(name, note, action, state):
        return (f'<div style="display: flex; align-items: center; gap: 12px; padding: 14px 0; border-top: 1px solid var(--line)">'
                f'<div style="flex: 1 1 auto; min-width: 0"><div style="font-weight: 600">{name}</div><div style="color: var(--text2); font-size: 12px">{note}</div></div>{state}{action}</div>')
    inner = (f'<div style="width: 560px; padding: 24px; border-radius: 12px; background: var(--card); border: 1px solid var(--line); display: flex; flex-direction: column; gap: 4px">'
             f'<div style="display: flex; flex-direction: column; gap: 4px; padding-bottom: 12px"><h2 style="margin: 0; font-size: 20px; font-weight: 600">Ask for a channel to start</h2>'
             f'<p style="margin: 0; color: var(--text2)">Patients message the clinic on these channels. Their messages, your replies and the agents’ replies all land in this inbox. Zunkiree connects each channel for you. Agents can’t message anyone until one is connected.</p></div>'
             + step('SMS', 'Works on every phone. Needed for reminders.', btn('Ask for SMS'), '')
             + step('WhatsApp', 'Needs a WhatsApp Business number for the clinic.', btn('Ask for it', 'neutral'), '')
             + step('Viber', 'Needs a Viber business account.', btn('Ask for it', 'neutral'), '')
             + step('Messenger', 'Connects the clinic’s Facebook page.', btn('Ask for it', 'neutral'), '')
             + f'<p style="margin: 12px 0 0; color: var(--text2); font-size: 12px">See them later in Settings → Channels. Patients must agree before you message them on a channel.</p></div>')
    return board('Inbox · Owner · Empty · first day · P2 · new', OW, 0, lst + blank_thread(inner))


def ow_loading():
    return fd.loading(OW, 9, 'Inbox · Owner · Loading · P2 · new', needs=9, filter_label='All branches')


def ow_error():
    h = thread_header('Nirmala KC', 'Viber · Baneshwor branch · English', chip('Kamala Shrestha is handling') + btn('Take over', 'neutral', 32) + iconbtn('more', 'More actions'))
    fail = (f'<div style="align-self: flex-end; display: flex; align-items: center; gap: 8px; font-size: 12px; color: #76000c">'
            f'{chip("Not delivered", "red")}<span>Viber did not accept the message · 9:31 am</span>'
            f'<button type="button" style="height: 28px; padding: 0 10px; border-radius: 10px; border: 0; background: var(--neutral); color: var(--text); font-size: 12px; font-weight: 500">Retry</button>'
            f'<button type="button" style="height: 28px; padding: 0 10px; border-radius: 10px; border: 0; background: transparent; color: var(--text); font-size: 12px; font-weight: 500">Send by SMS</button></div>')
    tail = [f'<div style="align-self: flex-end; max-width: 76%; display: flex; flex-direction: column; align-items: flex-end; gap: 4px">'
            f'<div style="padding: 10px 14px; border-radius: 12px 12px 4px 12px; background: #e2e2e2; border: 1px dashed #76000c">Great, I have booked you for Friday 27 Nov at 10:00 with Dr. Pandey. It is on us. See you then.</div>'
            f'<div style="display: flex; gap: 6px; font-size: 12px; color: var(--text2)"><span style="font-weight: 500; color: var(--text)">Kamala Shrestha</span><span>9:31 am</span></div></div>', fail]
    t = thread_pane(h, messages(nirmala_msgs(tail)), composer_locked('Kamala Shrestha is handling this conversation. You can read it, or take over.'))
    return board('Inbox · Owner · Error · not delivered · P2 · new', OW, 9, ow_list() + t + nirmala_panel())


def ow_paused():
    top = (f'<div role="status" style="flex: 0 0 auto; display: flex; align-items: center; gap: 12px; padding: 10px 20px; background: #fae19e; color: #4b3900">'
           f'<div style="flex: 1 1 auto"><span style="font-weight: 600">Agents are paused.</span> The AI budget for November is used up. Reminders on fixed templates still send. 16 conversations are waiting for staff.</div>'
           f'<button type="button" style="flex: 0 0 auto; white-space: nowrap; height: 32px; padding: 0 12px; border-radius: 10px; border: 0; background: var(--accent); color: #ffffff; font-weight: 500">Raise budget</button></div>')
    rows = [group('Needs a person', 16),
            conv('SL', 'Sarita Lama', '9:02 am', '५ बजे ठिक छ।', [chip('Waiting since 9:02', 'yellow')], 'WhatsApp', branch='Lalitpur', dev=True, unread=True),
            conv('MT', 'Manoj Thapa', '8:59 am', 'Is Dr. Pandey in on Tuesday?', [chip('Waiting since 8:59', 'yellow')], 'Viber', branch='Baneshwor', unread=True),
            conv('NK', 'Nirmala KC', '9:20 am', 'Thank you. Next Friday morning is good.', [chip('Kamala')], 'Viber', branch='Baneshwor', selected=True),
            conv('DR', 'Dipesh Rai', '8:58 am', 'What time do you open on Sunday?', [chip('Waiting since 8:58', 'yellow')], 'Viber', branch='Lalitpur', unread=True),
            conv('MS', 'Maya Shrestha', '8:14 am', 'It is still bleeding, I am worried', [chip('Urgent', 'red'), chip('Anita')], 'WhatsApp', branch='Lalitpur'),
            conv('PS', 'Prabin Shahi', '7:30 am', 'Can I get my X-ray on email?', [NEEDS, HO], 'Messenger', branch='Baneshwor')]
    lst = list_pane(''.join(rows), needs=16, filter_label='All branches')
    h = thread_header('Nirmala KC', 'Viber · Baneshwor branch · English', chip('Kamala Shrestha is handling') + btn('Take over', 'neutral', 32) + iconbtn('more', 'More actions'))
    t = thread_pane(h, messages(nirmala_msgs([])), composer_locked('Kamala Shrestha is handling this conversation. You can read it, or take over.'))
    return board('Inbox · Owner · Agents paused · P2 · new', OW, 16, lst + t + nirmala_panel(), top)


# ================================================================ read-only (Prakash Joshi)
RO = 'readonly'


def ro_normal():
    lst = ow_list().replace(btn('New message', 'neutral', 32, 'pen'), chip('View only'))
    lst = re.sub(r'<button[^>]*>Mine</button>', '', lst)
    h = thread_header('Nirmala KC', 'Viber · Baneshwor branch · English', chip('Kamala Shrestha is handling'))
    t = thread_pane(h, messages(nirmala_msgs([])), composer_locked('View only. Your access lets you read conversations, not reply, take over or assign.'))
    pnl = nirmala_panel().replace(btn('Book', 'neutral', 32) + btn('Call', 'neutral', 32, 'phone'), '')
    return board('Inbox · Read-only · Normal · P2 · new', RO, 0, lst + t + pnl)


ROWS = [
    ('Practitioner', [
        ('InboxPractitionerNormal', 'Inbox · Practitioner · Normal · P2 · new', pr_normal),
        ('InboxPractitionerEmpty', 'Inbox · Practitioner · Empty · P2 · new', pr_empty),
        ('InboxPractitionerLoading', 'Inbox · Practitioner · Loading · P2 · new', pr_loading),
        ('InboxPractitionerError', 'Inbox · Practitioner · Error · P2 · new', pr_error),
        ('InboxPractitionerPaused', 'Inbox · Practitioner · Agents paused · P2 · new', pr_paused),
        ('InboxPractitionerNoPermission', 'Inbox · Practitioner · No permission · P2 · new', pr_noperm)]),
    ('Manager', [
        ('InboxManagerNormal', 'Inbox · Manager · Normal · P2 · new', mg_normal),
        ('InboxManagerEmpty', 'Inbox · Manager · Empty · P2 · new', mg_empty),
        ('InboxManagerLoading', 'Inbox · Manager · Loading · P2 · new', mg_loading),
        ('InboxManagerError', 'Inbox · Manager · Error · P2 · new', mg_error),
        ('InboxManagerPaused', 'Inbox · Manager · Agents paused · P2 · new', mg_paused),
        ('InboxManagerAssign', 'Inbox · Manager · Assign · P2 · new', mg_assign)]),
    ('Owner', [
        ('InboxOwnerNormal', 'Inbox · Owner · Normal · P2 · new', ow_normal),
        ('InboxOwnerEmpty', 'Inbox · Owner · Empty · first day · P2 · new', ow_empty),
        ('InboxOwnerLoading', 'Inbox · Owner · Loading · P2 · new', ow_loading),
        ('InboxOwnerError', 'Inbox · Owner · Error · not delivered · P2 · new', ow_error),
        ('InboxOwnerPaused', 'Inbox · Owner · Agents paused · P2 · new', ow_paused)]),
    ('Read-only', [
        ('InboxReadOnlyNormal', 'Inbox · Read-only · Normal · P2 · new', ro_normal)]),
]
BOARDS = [b for _, bs in ROWS for b in bs]

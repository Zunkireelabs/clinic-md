from kit import *

R = 'frontdesk'
NEEDS = chip('Needs a person', 'yellow')
HO = chip('Handed off', 'agent')


def fd_list(sel='bikash', variant='normal'):
    rows = [group('Needs a person', 6)]
    rows.append(conv('MS', 'Maya Shrestha', '8:14 am', 'It is still bleeding, I am worried', [chip('Urgent', 'red'), HO], 'WhatsApp', selected=sel == 'maya', unread=sel != 'maya'))
    rows.append(conv('BT', 'Bikash Thapa', '7:55 am', 'Ok, waiting for your reply.', [NEEDS, HO], 'Viber', selected=sel == 'bikash'))
    rows.append(conv('KB', 'Kiran Basnet', '7:40 am', 'Can I come next week instead? Monday morning', [NEEDS, HO], 'SMS', unread=True))
    rows.append(conv('RA', 'Ramesh Adhikari', '7:12 am', 'Why is my bill 12,000? I paid 5,000 already', [NEEDS, HO], 'WhatsApp', unread=True))
    rows.append(conv('', '+977 980-5512345', 'Yesterday', 'मेरो छोराको दाँत दुख्यो, आज आउन मिल्छ?', [NEEDS, chip('No patient match')], 'SMS', unknown=True, dev=True))
    rows.append(conv('PL', 'Pooja Lama', 'Yesterday', 'Does my office health insurance cover braces?', [NEEDS, HO], 'Messenger'))
    rows.append(group('Agent handling', 23))
    rows.append(conv('SL', 'Sarita Lama', '9:02 am', '५ बजे ठिक छ।', [chip('Front desk agent', 'agent')], 'WhatsApp', selected=sel == 'sarita', dev=True))
    rows.append(conv('HK', 'Hari Prasad Koirala', '8:50 am', 'Agent: Your next visit is on 3 December at 11:00.', [chip('Follow-up agent', 'agent')], 'SMS'))
    return list_pane(''.join(rows))


def bikash_panel():
    return panel('BT', 'Bikash Thapa', 'Male · 42 · patient since March 2024',
                 btn('Book', 'neutral', 32) + btn('Take payment', 'neutral', 32) + btn('Call', 'neutral', 32, 'phone'),
                 [sec('Family', [kv('Son', 'Aarav Thapa, 14 · no visits yet')]),
                  sec('Visits', [kv('Next', 'None booked'), kv('Last', 'Scaling · 12 Aug 2025 · Dr. Sharma'), kv('Balance', 'NPR 0')]),
                  sec('Prices and limits', [kv('Braces', 'Metal, NPR 85,000 · consultation NPR 1,000'), kv('Discounts', 'Front desk: none · Manager: up to 15%')]),
                  sec('Messages allowed', [consent('Viber', 'green', 'Allowed'), consent('SMS', 'green', 'Allowed'), consent('WhatsApp', 'gray', 'Not asked')])])


BIKASH_SUB = 'Viber · +977 984-1234567 · English'


def bikash_msgs(tail):
    return [day('Yesterday'),
            msg_in('Hello, how much are braces for my son? He is 14.', '9:22 pm'),
            msg_agent('Namaste Bikash ji, I am Bright Smile’s AI assistant. Metal braces are NPR 85,000 for the full treatment, usually 18 to 24 months. The first consultation is NPR 1,000 and comes off the total if you go ahead.', 'Front desk agent', '9:23 pm · Read'),
            msg_in('If I pay the full amount at once, can you give 10% discount?', '9:31 pm'),
            msg_agent('I can’t offer discounts myself. I have passed your question to our team and someone will reply here tomorrow.', 'Front desk agent', '9:32 pm · Read'),
            event('Front desk agent handed off to a person · Discount · 9:40 pm', agent=True),
            day('Today'),
            msg_in('Ok, waiting for your reply.', '7:55 am')] + tail


def handoff_bikash(actions=None, extra_head=''):
    if actions is None:
        actions = btn('Take over') + btn('Assign to manager', 'neutral')
    return card(chip('Front desk agent handed off', 'agent') + small('Discount') + extra_head + meta_time('9:40 pm'),
                'Bikash Thapa asked for a discount on braces',
                p2('I quoted NPR 85,000 from the price list. He asked for 10% off if he pays in full. Discounts are outside what I may offer, so I told him someone will reply today.'),
                actions)


def normal():
    h = thread_header('Bikash Thapa', BIKASH_SUB, NEEDS + iconbtn('more', 'More actions'))
    t = thread_pane(h, messages(bikash_msgs([handoff_bikash()])),
                    composer_locked('The Front desk agent handed this to a person. Take over to reply.'))
    return board('Inbox · Front desk · Normal · P2 · new', R, 6, fd_list() + t + bikash_panel())


def empty():
    body = (group('Needs a person', 0) +
            f'<div style="margin: 4px 16px 8px; padding: 20px; border-radius: 12px; border: 1px solid var(--line); text-align: center; display: flex; flex-direction: column; gap: 6px; align-items: center">'
            f'<div style="width: 36px; height: 36px; border-radius: 9999px; background: #bce0bb; color: #00490b; display: flex; align-items: center; justify-content: center">{svg("check", 18, 2)}</div>'
            f'<div style="font-weight: 600">Nothing needs a person</div><div style="color: var(--text2); font-size: 12px">Agents are handling 4 conversations. Anything they hand off appears here first.</div></div>' +
            group('Agent handling', 4) +
            conv('SL', 'Sarita Lama', '9:02 am', '५ बजे ठिक छ।', [chip('Front desk agent', 'agent')], 'WhatsApp', dev=True) +
            conv('HK', 'Hari Prasad Koirala', '8:50 am', 'Agent: Your next visit is on 3 December at 11:00.', [chip('Follow-up agent', 'agent')], 'SMS') +
            conv('NP', 'Nisha Pradhan', '8:31 am', 'Thank you, see you at 11:30.', [chip('Follow-up agent', 'agent')], 'WhatsApp') +
            conv('RS', 'Rajan Shakya', '8:05 am', 'Agent: You are confirmed for 9:30 today with Dr. Sharma.', [chip('Follow-up agent', 'agent')], 'SMS'))
    t = blank_thread(centre('inbox', 'gray', 'No conversation open', 'Pick a conversation on the left. The agents keep handling the rest and will hand off anything they can’t do.'))
    return board('Inbox · Front desk · Empty · P2 · new', R, 0, list_pane(body, needs=0) + t)


def skel_rows(n):
    out = []
    for i in range(n):
        w1, w2 = ('52%', '84%') if i % 2 == 0 else ('40%', '70%')
        out.append(f'<div style="display: flex; gap: 12px; padding: 12px; margin: 0 8px">{sk("36px", 36, 9999)}'
                   f'<div style="flex: 1 1 auto; display: flex; flex-direction: column; gap: 8px">{sk(w1, 14)}{sk(w2, 12)}'
                   f'<div style="display: flex; gap: 6px">{sk("96px", 20, 9999)}{sk("56px", 20, 9999)}</div></div></div>')
    return ''.join(out)


def skel_thread(head=True):
    h = (f'<header style="flex: 0 0 auto; display: flex; align-items: center; gap: 12px; min-height: 68px; box-sizing: border-box; padding: 12px 20px; background: var(--card); border-bottom: 1px solid var(--line)">'
         f'<div style="flex: 1 1 auto; display: flex; flex-direction: column; gap: 6px">{sk("180px", 16)}{sk("260px", 12)}</div>{sk("110px", 20, 9999)}</header>')
    bubbles = (f'<div style="flex: 1 1 auto; padding: 20px 24px; display: flex; flex-direction: column; justify-content: flex-end; gap: 16px" aria-busy="true">'
               f'<div style="align-self: flex-start">{sk("320px", 44, 12)}</div><div style="align-self: flex-end">{sk("380px", 84, 12)}</div>'
               f'<div style="align-self: flex-start">{sk("260px", 44, 12)}</div><div style="align-self: flex-end">{sk("300px", 64, 12)}</div>'
               f'<div style="align-self: stretch">{sk("100%", 150, 12)}</div></div>')
    c = (f'<div style="flex: 0 0 auto; min-height: 64px; box-sizing: border-box; padding: 14px 20px; background: var(--card); border-top: 1px solid var(--line)">{sk("60%", 14)}</div>')
    return f'<section aria-label="Conversation" style="flex: 1 1 auto; min-width: 0; display: flex; flex-direction: column; background: var(--body)">{h}{bubbles}{c}</section>'


def loading(role=R, badge=6, title='Inbox · Front desk · Loading · P2 · new', top='', needs=6, mine=None, show_new=True, tab='all', filter_label='Filters'):
    body = f'<div aria-busy="true">{skel_rows(8)}</div>'
    return board(title, role, badge, list_pane(body, selected_tab=tab, needs=needs, mine_label=mine, show_new=show_new, filter_label=filter_label) + skel_thread() + panel_skeleton(), top)


def error():
    h = thread_header('Bikash Thapa', BIKASH_SUB, NEEDS + iconbtn('more', 'More actions'))
    mid = (f'<div style="flex: 1 1 auto; display: flex; align-items: center; justify-content: center">'
           f'<div style="margin: 0 24px; border-radius: 12px; border: 1px solid var(--line); background: var(--card)">'
           + centre('alert', 'red', 'This conversation did not load', 'The messages are safe. This is a connection problem on our side. New messages from Bikash still arrive.',
                    btn('Try again', 'neutral') + btn('Call Bikash', 'plain', icon='phone')) + '</div></div>')
    t = thread_pane(h, mid, composer_locked('You can reply once the conversation loads.'))
    return board('Inbox · Front desk · Error · P2 · new', R, 6, fd_list() + t + bikash_panel())


def paused():
    rows = [group('Needs a person', 11)]
    rows.append(conv('MS', 'Maya Shrestha', '8:14 am', 'It is still bleeding, I am worried', [chip('Urgent', 'red'), HO], 'WhatsApp', unread=True))
    rows.append(conv('SL', 'Sarita Lama', '9:02 am', '५ बजे ठिक छ।', [chip('Waiting since 9:02', 'yellow')], 'WhatsApp', selected=True, dev=True))
    rows.append(conv('DR', 'Dipesh Rai', '8:58 am', 'What time do you open on Sunday?', [chip('Waiting since 8:58', 'yellow')], 'Viber', unread=True))
    rows.append(conv('LT', 'Laxmi Tamang', '8:47 am', 'Can I pay by Fonepay at the counter?', [chip('Waiting since 8:47', 'yellow')], 'WhatsApp', unread=True))
    rows.append(conv('BT', 'Bikash Thapa', '7:55 am', 'Ok, waiting for your reply.', [NEEDS, HO], 'Viber'))
    rows.append(conv('KB', 'Kiran Basnet', '7:40 am', 'Can I come next week instead? Monday morning', [NEEDS, HO], 'SMS'))
    rows.append(conv('RA', 'Ramesh Adhikari', '7:12 am', 'Why is my bill 12,000? I paid 5,000 already', [NEEDS, HO], 'WhatsApp'))
    lst = list_pane(''.join(rows), needs=11)
    h = thread_header('Sarita Lama', 'WhatsApp · +977 981-3345678 · Nepali', chip('Waiting for a person', 'yellow') + iconbtn('more', 'More actions'))
    msgs = messages([day('Today'),
                     msg_in('नमस्ते, दाँत सफा गर्न आउन मिल्छ? बिहीबार बेलुका?', '8:36 am', dev=True),
                     msg_agent('नमस्ते सरिता जी, म Bright Smile को AI सहायक हुँ। बिहीबार ३ बजे वा ५ बजे Dr. Sharma सँग समय खाली छ। कुन समय मिल्छ?', 'Front desk agent', '8:37 am · Read', dev=True),
                     event('Agents paused at 8:40 am. The AI service is not responding.', 'pause'),
                     msg_in('५ बजे ठिक छ।', '9:02 am', dev=True),
                     msg_person('धन्यवाद, Bright Smile बाट छिट्टै जवाफ आउनेछ।', 'Clinic’s fixed reply', '9:02 am · Read', dev=True),
                     event('Thursday 26 Nov, 5:00 pm with Dr. Sharma is still free.', 'calendar')])
    t = thread_pane(h, msgs, composer(channel_line='Sending on WhatsApp as Anita Karki'))
    pnl = panel('SL', 'Sarita Lama', 'Female · 29 · patient since June 2023',
                btn('Book', 'neutral', 32) + btn('Call', 'neutral', 32, 'phone'),
                [sec('Visits', [kv('Next', 'None booked'), kv('Last', 'Scaling · 2 May 2026 · Dr. Sharma'), kv('Due', 'Cleaning, 6-month recall')]),
                 sec('Alerts', [kv('Medical', 'None recorded')]),
                 sec('Messages allowed', [consent('WhatsApp', 'green', 'Allowed'), consent('SMS', 'green', 'Allowed')])])
    top = banner('Agents are paused.', 'The AI service is not responding. Patients who write get the clinic’s fixed reply. Conversations wait for a person, so reply here.', 'Details')
    return board('Inbox · Front desk · Agents paused · P2 · new', R, 11, lst + t + pnl, top)


def taken_over():
    """Anita has taken over Maya's urgent thread and is picking a template."""
    h = thread_header('Maya Shrestha', 'WhatsApp · +977 980-1122334 · Nepali',
                      chip('You are handling') + btn('Hand back', 'neutral', 32, 'handback') + iconbtn('more', 'More actions'))
    msgs = messages([day('Thursday 19 November'),
                     msg_agent('नमस्ते माया जी, दाँत निकालेपछि कस्तो महसुस भइरहेको छ? केही समस्या भए यहाँ लेख्नुहोला।', 'Follow-up agent', '10:00 am · Read · aftercare check-in', dev=True),
                     day('Today'),
                     msg_in('रगत अझै आइरहेको छ, मलाई डर लाग्यो।', '8:12 am', dev=True),
                     msg_agent('म Bright Smile को AI सहायक हुँ। म स्वास्थ्य सल्लाह दिन सक्दिनँ। क्लिनिकबाट कसैले आज बिहान तपाईंलाई फोन गर्नुहुनेछ।', 'Follow-up agent', '8:13 am · Read', dev=True),
                     event('Follow-up agent handed off as urgent · also sent to Dr. Sharma · 8:14 am', agent=True),
                     event('Anita Karki took over · 8:20 am', 'user'),
                     event('Anita Karki called Maya · 4 min · 8:22 am', 'phone')])
    pick = (f'<div role="listbox" aria-label="Templates" style="position: absolute; left: 16px; bottom: 132px; width: 400px; padding: 8px; border-radius: 12px; background: var(--card); border: 1px solid var(--line); box-shadow: 0 2px 4px rgba(0,0,0,0.05), 0 4px 8px rgba(0,0,0,0.10); display: flex; flex-direction: column; gap: 2px">'
            f'<label style="display: flex; align-items: center; gap: 8px; height: 36px; padding: 0 10px; border-radius: 10px; background: var(--body); color: var(--text2)">{svg("search", 16, 1.8)}<input type="text" placeholder="Search templates" style="flex: 1 1 auto; min-width: 0; border: 0; outline: 0; background: transparent; font: inherit"></label>'
            f'<div style="padding: 8px 10px 2px; font-size: 12px; color: var(--text2)">Nepali · WhatsApp</div>'
            + ''.join(
                f'<div role="option" aria-selected="{sel}" style="padding: 8px 10px; border-radius: 10px; background: {bg}; display: flex; flex-direction: column; gap: 2px">'
                f'<div style="display: flex; align-items: center; gap: 8px"><span style="font-weight: 500">{n}</span><span style="margin-left: auto; color: var(--text2); font-size: 12px">{tag}</span></div>'
                f'<div style="color: var(--text2); font-size: 12px; line-height: 1.6; white-space: nowrap; overflow: hidden; text-overflow: ellipsis">{pv}</div></div>'
                for n, tag, pv, sel, bg in [
                    ('Book a check visit', 'Fills date, time, doctor', 'नमस्ते {first name} जी, {doctor} ले आज {time} मा तपाईंलाई हेर्न सक्नुहुन्छ…', 'true', 'var(--neutral)'),
                    ('We will call you', 'Fills time', 'नमस्ते {first name} जी, क्लिनिकबाट {time} भित्र फोन आउनेछ…', 'false', 'transparent'),
                    ('Directions to the clinic', 'Fills branch', '{branch} शाखा, Bright Smile, पुल्चोक…', 'false', 'transparent'),
                ]) +
            f'<div style="padding: 8px 10px 4px; border-top: 1px solid var(--line); margin-top: 4px; font-size: 12px; color: var(--text2)">Clinical advice templates are sent by a practitioner. Your manager edits templates.</div></div>')
    comp = composer(text='नमस्ते माया जी, Dr. Sharma ले आज बिहान १०:३० मा तपाईंलाई हेर्न सक्नुहुन्छ। आउन मिल्छ? — Bright Smile',
                    channel_line='Sending on WhatsApp as Anita Karki', dev=True)
    t = thread_pane(h, msgs, comp, pick)
    pnl = panel('MS', 'Maya Shrestha', 'Female · 36 · patient since January 2025',
                btn('Book', 'neutral', 32) + btn('Call', 'neutral', 32, 'phone'),
                [sec('Alerts', [kv('Medical', chip('On blood thinners', 'red'))]),
                 sec('Visits', [kv('Last', 'Extraction, lower left molar · Thu 19 Nov · Dr. Sharma'), kv('Next', 'None booked'),
                                kv('Free today', 'Dr. Sharma 10:30 · 12:45')]),
                 sec('Messages allowed', [consent('WhatsApp', 'green', 'Allowed'), consent('SMS', 'green', 'Allowed')])])
    return board('Inbox · Front desk · Taken over, template · P2 · new', R, 5, fd_list('maya') + t + pnl)


def handed_back():
    h = thread_header('Bikash Thapa', BIKASH_SUB, chip('Front desk agent', 'agent') + btn('Take over', 'neutral', 32))
    tail = [event('Anita Karki took over · 10:02 am', 'user'),
            msg_person('Namaste Bikash ji. A discount for full payment is possible. Our manager, Suresh, will confirm it at the consultation. I have booked Aarav for a braces consultation on Monday 23 Nov at 4:00 pm with Dr. Sharma. Does that suit you?', 'Anita Karki', '10:06 am · Read'),
            msg_in('Yes ok, thank you.', '10:11 am'),
            event('Booked Aarav Thapa · Braces consultation · Mon 23 Nov 4:00 pm · Dr. Sharma', 'calendar'),
            event('Anita Karki handed back to the Front desk agent · 10:14 am', 'handback'),
            '<div aria-hidden="true" style="flex: 0 0 44px"></div>']
    msgs = messages(bikash_msgs([]) [4:] + tail)
    toast = (f'<div role="status" style="position: absolute; left: 50%; bottom: 80px; transform: translateX(-50%); display: flex; align-items: center; gap: 16px; padding: 10px 12px 10px 16px; border-radius: 12px; background: var(--accent); color: #ffffff; box-shadow: 0 2px 4px rgba(0,0,0,0.05), 0 4px 8px rgba(0,0,0,0.10); white-space: nowrap">'
             f'<span>Handed back. The agent sends the reminder and replies if Bikash writes.</span>'
             f'<button type="button" style="height: 28px; padding: 0 10px; border-radius: 10px; border: 0; background: rgba(255,255,255,0.16); color: #ffffff; font-size: 12px; font-weight: 500">Undo</button></div>')
    t = thread_pane(h, msgs, composer_locked('The Front desk agent is handling this conversation. Take over to reply.'), toast)
    pnl = panel('BT', 'Bikash Thapa', 'Male · 42 · patient since March 2024',
                btn('Book', 'neutral', 32) + btn('Take payment', 'neutral', 32) + btn('Call', 'neutral', 32, 'phone'),
                [sec('Family', [kv('Son', 'Aarav Thapa, 14')]),
                 sec('Visits', [kv('Next', 'Aarav · Braces consultation · Mon 23 Nov 4:00 pm · Dr. Sharma'), kv('Balance', 'NPR 0')]),
                 sec('Notes for the team', [kv('Discount', 'Asked for 10% for full payment. Suresh to confirm at the consultation. · Anita, 10:14 am')]),
                 sec('Messages allowed', [consent('Viber', 'green', 'Allowed'), consent('SMS', 'green', 'Allowed'), consent('WhatsApp', 'gray', 'Not asked')])])
    rows = [group('Needs a person', 5),
            conv('MS', 'Maya Shrestha', '8:14 am', 'It is still bleeding, I am worried', [chip('Urgent', 'red'), HO], 'WhatsApp', unread=True),
            conv('KB', 'Kiran Basnet', '7:40 am', 'Can I come next week instead? Monday morning', [NEEDS, HO], 'SMS', unread=True),
            conv('RA', 'Ramesh Adhikari', '7:12 am', 'Why is my bill 12,000? I paid 5,000 already', [NEEDS, HO], 'WhatsApp', unread=True),
            conv('', '+977 980-5512345', 'Yesterday', 'मेरो छोराको दाँत दुख्यो, आज आउन मिल्छ?', [NEEDS, chip('No patient match')], 'SMS', unknown=True, dev=True),
            conv('PL', 'Pooja Lama', 'Yesterday', 'Does my office health insurance cover braces?', [NEEDS, HO], 'Messenger'),
            group('Agent handling', 24),
            conv('BT', 'Bikash Thapa', '10:14 am', 'Yes ok, thank you.', [chip('Front desk agent', 'agent')], 'Viber', selected=True),
            conv('SL', 'Sarita Lama', '9:02 am', '५ बजे ठिक छ।', [chip('Front desk agent', 'agent')], 'WhatsApp', dev=True),
            conv('HK', 'Hari Prasad Koirala', '8:50 am', 'Agent: Your next visit is on 3 December at 11:00.', [chip('Follow-up agent', 'agent')], 'SMS')]
    lst = list_pane(''.join(rows), needs=5)
    return board('Inbox · Front desk · Handed back · P2 · new', R, 5, lst + t + pnl)


def agent_handling():
    h = thread_header('Sarita Lama', 'WhatsApp · +977 981-3345678 · Nepali', chip('Front desk agent', 'agent') + btn('Take over', 'neutral', 32) + iconbtn('more', 'More actions'))
    approval = card(chip('Front desk agent drafted', 'agent') + small('Booking · WhatsApp') + meta_time('9:02 am'),
                    'Book Sarita Lama for a cleaning on Thursday 26 Nov at 5:00 pm',
                    f'<div style="padding: 12px 16px; border-radius: 10px; background: var(--body); display: flex; flex-direction: column; gap: 4px">'
                    f'<div>Scaling and polishing · 45 min · Dr. Sharma · Chair 1</div><div style="color: var(--text2); font-size: 12px">Then I send: “तपाईंको समय बिहीबार ५ बजे पक्का भयो। — Bright Smile”</div></div>',
                    btn('Approve and book') + btn('Edit', 'neutral') + btn('Reject', 'plain'),
                    note='Why: she asked for Thursday evening · 6-month recall due · slot is free. <a href="#">View record</a>')
    msgs = messages([day('Today'),
                     msg_in('नमस्ते, दाँत सफा गर्न आउन मिल्छ? बिहीबार बेलुका?', '8:36 am', dev=True),
                     msg_agent('नमस्ते सरिता जी, म Bright Smile को AI सहायक हुँ। बिहीबार ३ बजे वा ५ बजे Dr. Sharma सँग समय खाली छ। कुन समय मिल्छ?', 'Front desk agent', '8:37 am · Read', dev=True),
                     msg_in('५ बजे ठिक छ।', '9:02 am', dev=True),
                     msg_agent('धन्यवाद! म तपाईंको समय पक्का गर्दैछु, एकछिन पर्खनुहोला।', 'Front desk agent', '9:02 am · Read', dev=True),
                     approval])
    t = thread_pane(h, msgs, composer_locked('The Front desk agent is handling this conversation. Take over to reply.'))
    pnl = panel('SL', 'Sarita Lama', 'Female · 29 · patient since June 2023',
                btn('Book', 'neutral', 32) + btn('Call', 'neutral', 32, 'phone'),
                [sec('Visits', [kv('Next', 'None booked'), kv('Last', 'Scaling · 2 May 2026 · Dr. Sharma'), kv('Due', 'Cleaning, 6-month recall')]),
                 sec('Alerts', [kv('Medical', 'None recorded')]),
                 sec('Messages allowed', [consent('WhatsApp', 'green', 'Allowed'), consent('SMS', 'green', 'Allowed')])])
    return board('Inbox · Front desk · Agent handling, approval · P2 · new', R, 6, fd_list('sarita') + t + pnl)


def new_message():
    base = fd_list() + thread_pane(thread_header('Bikash Thapa', BIKASH_SUB, NEEDS + iconbtn('more', 'More actions')),
                                   messages(bikash_msgs([handoff_bikash()])),
                                   composer_locked('The Front desk agent handed this to a person. Take over to reply.')) + bikash_panel()

    def ch(name, kind, label, note, on=False, disabled=False):
        ring = 'border: 2px solid var(--accent)' if on else 'border: 1px solid var(--line)'
        op = '; opacity: 0.6' if disabled else ''
        dot = ('<span style="flex: 0 0 16px; height: 16px; border-radius: 9999px; border: 5px solid var(--accent); box-sizing: border-box"></span>' if on else
               '<span style="flex: 0 0 16px; height: 16px; border-radius: 9999px; border: 1px solid rgba(0,0,0,0.3); box-sizing: border-box"></span>')
        dis = ' aria-disabled="true"' if disabled else ''
        return (f'<div role="radio" aria-checked="{"true" if on else "false"}"{dis} style="display: flex; align-items: center; gap: 10px; padding: 10px 12px; border-radius: 10px; {ring}{op}">'
                f'{dot}<div style="flex: 1 1 auto"><div style="font-weight: 500">{name}</div><div style="color: var(--text2); font-size: 12px">{note}</div></div>{chip(label, kind)}</div>')
    field = 'display: flex; flex-direction: column; gap: 6px'
    lab = 'font-weight: 500'
    dialog = (f'<div style="position: absolute; inset: 0; background: rgba(0,0,0,0.32); display: flex; align-items: center; justify-content: center">'
              f'<div role="dialog" aria-modal="true" aria-labelledby="nm" style="width: 560px; box-sizing: border-box; padding: 24px; border-radius: 12px; background: var(--card); box-shadow: 0 8px 24px rgba(0,0,0,0.18); display: flex; flex-direction: column; gap: 16px">'
              f'<div style="display: flex; align-items: center"><h2 id="nm" style="margin: 0; font-size: 20px; font-weight: 600">New message</h2><span style="margin-left: auto">{iconbtn("x", "Close")}</span></div>'
              f'<div style="{field}"><span style="{lab}">Patient</span><div style="display: flex; align-items: center; gap: 10px; height: 44px; box-sizing: border-box; padding: 0 12px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16)">{avatar("RA", 28)}<span style="flex: 1 1 auto">Ramesh Adhikari <span style="color: var(--text2)">· +977 985-1002003</span></span>{iconbtn("x", "Clear patient", 28)}</div></div>'
              f'<div role="radiogroup" aria-label="Channel" style="{field}"><span style="{lab}">Channel</span>'
              + ch('WhatsApp', 'green', 'Allowed', 'Agreed at the front desk, 4 Feb 2025', on=True)
              + ch('SMS', 'green', 'Allowed', 'Agreed at the front desk, 4 Feb 2025')
              + ch('Viber', 'gray', 'Not asked', 'Ask Ramesh first. You can’t message on a channel he hasn’t agreed to.', disabled=True) + '</div>'
              f'<div style="{field}"><span style="{lab}">Template</span><div style="display: flex; align-items: center; height: 36px; box-sizing: border-box; padding: 0 12px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16)"><span style="flex: 1 1 auto">Bill question: we will explain</span>{svg("down", 16, 1.8, "#474747")}</div>'
              f'<div style="padding: 12px 16px; border-radius: 10px; background: var(--body); line-height: 1.6">नमस्ते रमेश जी, तपाईंको बिलबारे प्रश्नको लागि धन्यवाद। तपाईंले NPR 5,000 तिरिसक्नुभएको छ र NPR 12,000 बाँकी छ। विवरण यो लिङ्कमा छ। — Bright Smile</div>'
              f'<span style="color: var(--text2); font-size: 12px">Amounts are filled from Ramesh’s record. You can edit the text before sending.</span></div>'
              f'<div style="display: flex; align-items: center; gap: 8px"><span style="color: var(--text2); font-size: 12px">Sent as Anita Karki. Replies come to this inbox.</span><span style="margin-left: auto"></span>{btn("Cancel", "plain")}{btn("Send")}</div>'
              f'</div></div>')
    return board('Inbox · Front desk · New message · P2 · new', R, 6, base, cover=dialog)


def stopped():
    rows = [group('Results for “Sunil”', 1),
            conv('SM', 'Sunil Maharjan', '12 Nov', 'STOP', [chip('SMS stopped', 'red')], 'SMS', selected=True)]
    lst = list_pane(''.join(rows), search_value='Sunil')
    h = thread_header('Sunil Maharjan', 'SMS · +977 984-7766554 · English', chip('SMS stopped', 'red') + iconbtn('more', 'More actions'))
    msgs = messages([day('Tuesday 11 November'),
                     msg_agent('Bright Smile: Namaste Sunil ji, your check-up is tomorrow, 12 Nov, at 11:00 with Dr. Joshi. Reply YES to confirm or call 01-5520000. Reply STOP to stop messages.', 'Follow-up agent', '5:00 pm · Delivered'),
                     day('Wednesday 12 November'),
                     msg_in('STOP', '6:40 pm'),
                     event('Sunil stopped SMS messages · recorded in his consents · 6:40 pm', 'x'),
                     msg_agent('Bright Smile: You will not get more SMS from us. To start again, tell the front desk or reply START.', 'Follow-up agent', '6:40 pm · Delivered · required reply')])
    comp = composer_locked('Sunil stopped SMS on 12 Nov, so you can’t send SMS. You can call him. Another channel needs his agreement first.',
                           btn('Call Sunil', 'neutral', 36, 'phone'))
    t = thread_pane(h, msgs, comp)
    pnl = panel('SM', 'Sunil Maharjan', 'Male · 51 · patient since 2022',
                btn('Book', 'neutral', 32) + btn('Call', 'neutral', 32, 'phone'),
                [sec('Visits', [kv('Last', 'Check-up · 12 Nov 2026 · Dr. Joshi'), kv('Next', 'None booked')]),
                 sec('Messages allowed', [consent('SMS', 'red', 'Stopped 12 Nov'), consent('WhatsApp', 'gray', 'Not asked'), consent('Viber', 'gray', 'Not asked')]),
                 sec('Agents', [kv('Reminders', 'Follow-up agent will not message Sunil. Booking reminders reach him by phone call from staff.')])])
    return board('Inbox · Front desk · Messages stopped · P2 · new', R, 6, lst + t + pnl)


BOARDS = [
    ('InboxFrontDeskNormal', 'Inbox · Front desk · Normal · P2 · new', normal),
    ('InboxFrontDeskEmpty', 'Inbox · Front desk · Empty · P2 · new', empty),
    ('InboxFrontDeskLoading', 'Inbox · Front desk · Loading · P2 · new', loading),
    ('InboxFrontDeskError', 'Inbox · Front desk · Error · P2 · new', error),
    ('InboxFrontDeskPaused', 'Inbox · Front desk · Agents paused · P2 · new', paused),
    ('InboxFrontDeskTakenOver', 'Inbox · Front desk · Taken over, template · P2 · new', taken_over),
    ('InboxFrontDeskHandedBack', 'Inbox · Front desk · Handed back · P2 · new', handed_back),
    ('InboxFrontDeskAgent', 'Inbox · Front desk · Agent handling, approval · P2 · new', agent_handling),
    ('InboxFrontDeskNewMessage', 'Inbox · Front desk · New message · P2 · new', new_message),
    ('InboxFrontDeskStopped', 'Inbox · Front desk · Messages stopped · P2 · new', stopped),
]

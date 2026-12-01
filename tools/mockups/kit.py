# Shared parts for the Inbox boards. Output is literal inline-styled markup, matching the Home boards.

H = 900  # board height: one desktop viewport

ICON = {
    'home': 'M3 10.5 12 3l9 7.5V20a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z',
    'inbox': 'M4 5h16v14H4zM4 14h4l2 3h4l2-3h4',
    'calendar': 'M4 6h16v14H4zM4 11h16M8 3v5M16 3v5',
    'patients': 'M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4 21c0-4 3.6-6 8-6s8 2 8 6',
    'money': 'M3 7h18v10H3zM12 14.5a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5z',
    'team': 'M9 11a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7zM2.5 20c0-3.5 3-5.5 6.5-5.5s6.5 2 6.5 5.5M16 4.2a3.5 3.5 0 0 1 0 6.6M18 14.8c2.1.6 3.5 2.3 3.5 5.2',
    'agents': 'M12 3l1.9 5.1L19 10l-5.1 1.9L12 17l-1.9-5.1L5 10l5.1-1.9zM19 16v4M17 18h4',
    'reports': 'M4 20V10M10 20V4M16 20v-7M2 20h20',
    'settings': 'M4 6h9M17 6h3M4 12h3M11 12h9M4 18h11M19 18h1M15 4v4M9 10v4M17 16v4',
    'spark': 'M12 3l1.9 5.1L19 10l-5.1 1.9L12 17l-1.9-5.1L5 10l5.1-1.9z',
    'search': 'M11 18a7 7 0 1 0 0-14 7 7 0 0 0 0 14zM20 20l-4-4',
    'filter': 'M4 6h16M7 12h10M10 18h4',
    'pen': 'M4 20h4L19 9l-4-4L4 16zM13.5 6.5l4 4',
    'phone': 'M5 4h4l2 5-2.5 1.5a11 11 0 0 0 5 5L15 13l5 2v4a2 2 0 0 1-2 2A16 16 0 0 1 3 6a2 2 0 0 1 2-2z',
    'more': 'M5 12h.01M12 12h.01M19 12h.01',
    'clip': 'M21 11l-8.5 8.5a5 5 0 0 1-7-7L14 4a3.5 3.5 0 0 1 5 5l-8.5 8.5a2 2 0 0 1-3-3L15 7',
    'template': 'M6 3h9l4 4v14H6zM14 3v5h5M9 12h7M9 16h7',
    'lock': 'M6 11h12v10H6zM8.5 11V8a3.5 3.5 0 0 1 7 0v3',
    'alert': 'M12 7v6M12 17h.01',
    'check': 'M5 12l5 5 9-10',
    'x': 'M6 6l12 12M18 6L6 18',
    'down': 'M6 9l6 6 6-6',
    'image': 'M4 5h16v14H4zM4 16l5-5 4 4 3-3 4 4M15 9h.01',
    'handback': 'M9 14l-5-5 5-5M4 9h10a6 6 0 0 1 0 12h-3',
    'user': 'M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4 21c0-4 3.6-6 8-6s8 2 8 6',
    'link': 'M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1',
    'plug': 'M9 3v5M15 3v5M6 8h12v3a6 6 0 0 1-12 0zM12 17v4',
    'pause': 'M9 5v14M15 5v14',
    'eye': 'M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7S2 12 2 12zM12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6z',
}


def svg(name, size=18, sw=1.7, color='currentColor'):
    return (f'<svg aria-hidden="true" width="{size}" height="{size}" viewBox="0 0 24 24" fill="none" stroke="{color}" '
            f'stroke-width="{sw}" stroke-linecap="round" stroke-linejoin="round"><path d="{ICON[name]}"></path></svg>')


CHIP = {
    'gray': ('#e2e2e2', '#1b1b1b'), 'green': ('#bce0bb', '#00490b'), 'yellow': ('#fae19e', '#4b3900'),
    'red': ('#ffc4be', '#76000c'), 'agent': ('var(--agent-muted)', 'var(--on-agent-muted)'),
}


def chip(text, kind='gray'):
    bg, ink = CHIP[kind]
    icon = svg('spark', 12, 2) if kind == 'agent' else ''
    return (f'<span style="display: inline-flex; align-items: center; gap: 4px; height: 20px; box-sizing: border-box; '
            f'padding: 0 8px; border-radius: 9999px; font-size: 12px; font-weight: 500; line-height: 20px; white-space: nowrap; '
            f'background: {bg}; color: {ink}">{icon}{text}</span>')


def btn(text, kind='primary', size=36, icon=None, disabled=False, extra=''):
    bg, ink = {'primary': ('var(--accent)', '#ffffff'), 'neutral': ('var(--neutral)', 'var(--text)'),
               'plain': ('transparent', 'var(--text)')}[kind]
    if disabled:
        bg, ink = ('var(--neutral)', '#919191')
    ic = svg(icon, 16, 1.8) if icon else ''
    fs = '; font-size: 12px' if size <= 28 else ''
    pad = 10 if size <= 28 else 12
    dis = ' disabled' if disabled else ''
    return (f'<button type="button"{dis} style="flex: 0 0 auto; white-space: nowrap; display: inline-flex; align-items: center; gap: 6px; '
            f'height: {size}px; padding: 0 {pad}px; border-radius: 10px; border: 0; font-weight: 500{fs}; background: {bg}; color: {ink}{extra}">{ic}{text}</button>')


def iconbtn(name, label, size=32):
    return (f'<button type="button" aria-label="{label}" style="flex: 0 0 auto; width: {size}px; height: {size}px; border-radius: 10px; '
            f'border: 0; background: transparent; color: var(--text2); display: inline-flex; align-items: center; justify-content: center">{svg(name, 18, 1.8)}</button>')


def sk(w, h, r=6):
    return f'<div style="flex: 0 0 auto; background: #d4d4d4; width: {w}; height: {h}px; border-radius: {r}px"></div>'


# ---------------------------------------------------------------- sidebar

NAVS = {
    'frontdesk': ['Home', 'Inbox', 'Calendar', 'Patients', 'Money', 'Agents'],
    'practitioner': ['Home', 'Inbox', 'Calendar', 'Patients', 'Team', 'Reports'],
    'manager': ['Home', 'Inbox', 'Calendar', 'Patients', 'Money', 'Team', 'Agents', 'Reports'],
    'owner': ['Home', 'Inbox', 'Calendar', 'Patients', 'Money', 'Team', 'Agents', 'Reports'],
    'readonly': ['Home', 'Inbox', 'Calendar', 'Patients', 'Money', 'Team', 'Agents', 'Reports'],
}
PEOPLE = {
    'frontdesk': ('AK', 'Anita Karki', 'Front desk', 'Lalitpur branch'),
    'practitioner': ('RJ', 'Dr. Ritu Joshi', 'Practitioner', 'Lalitpur branch'),
    'manager': ('SB', 'Suresh Bhandari', 'Manager', 'Lalitpur branch'),
    'owner': ('AS', 'Dr. Anil Sharma', 'Owner', 'All branches'),
    'readonly': ('PJ', 'Prakash Joshi', 'Read-only', 'All branches'),
}


def sidebar(role, badge, active='Inbox'):
    ini, name, label, branch = PEOPLE[role]
    items = []
    for item in NAVS[role]:
        on = item == active
        bg = 'var(--neutral)' if on else 'transparent'
        ink = 'var(--text)' if on else 'var(--text2)'
        cur = ' aria-current="page"' if on else ''
        b = ''
        if item == 'Inbox' and badge:
            b = (f'<span style="display: inline-flex; align-items: center; height: 20px; box-sizing: border-box; padding: 0 8px; '
                 f'border-radius: 9999px; font-size: 12px; font-weight: 500; line-height: 20px; background: var(--accent); color: #ffffff">{badge}</span>')
        items.append(f'<a href="#"{cur} style="display: flex; align-items: center; gap: 10px; height: 36px; box-sizing: border-box; padding: 0 10px; '
                     f'border-radius: 10px; text-decoration: none; font-weight: 500; background: {bg}; color: {ink}">{svg(item.lower())}'
                     f'<span style="flex: 1 1 auto">{item}</span>{b}</a>')
    settings = ''
    if role != 'frontdesk':
        son = active == 'Settings'
        settings = (f'<a href="#"{" aria-current=\"page\"" if son else ""} style="display: flex; align-items: center; gap: 10px; height: 36px; padding: 0 10px; border-radius: 10px; '
                    f'text-decoration: none; font-weight: 500; background: {"var(--neutral)" if son else "transparent"}; color: {"var(--text)" if son else "var(--text2)"}">{svg("settings")}<span>Settings</span></a>')
    return (f'<aside style="flex: 0 0 232px; box-sizing: border-box; padding: 16px 12px; display: flex; flex-direction: column; gap: 16px; border-right: 1px solid var(--line)">'
            f'<button type="button" aria-label="Switch branch: Bright Smile, {branch}" style="display: flex; align-items: center; gap: 10px; padding: 6px 8px; border: 0; border-radius: 10px; background: transparent; text-align: left; color: var(--text)">'
            f'<span style="flex: 0 0 32px; height: 32px; border-radius: 10px; background: var(--accent); color: #ffffff; display: flex; align-items: center; justify-content: center; font-weight: 700; font-size: 12px">BS</span>'
            f'<span style="flex: 1 1 auto; min-width: 0"><span style="display: block; font-weight: 600">Bright Smile</span><span style="display: block; color: var(--text2); font-size: 12px">{branch}</span></span>'
            f'<svg aria-hidden="true" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="#6a6a6a" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M8 10l4-4 4 4M8 14l4 4 4-4"></path></svg></button>'
            f'<nav aria-label="Main" style="display: flex; flex-direction: column; gap: 2px">{"".join(items)}</nav>'
            f'<div style="margin-top: auto; display: flex; flex-direction: column; gap: 8px">{settings}'
            f'<div style="display: flex; align-items: center; gap: 10px; padding: 8px 10px; border-top: 1px solid var(--line)">'
            f'<span style="flex: 0 0 28px; height: 28px; border-radius: 9999px; background: #e2e2e2; display: flex; align-items: center; justify-content: center; font-weight: 600; font-size: 12px">{ini}</span>'
            f'<span style="min-width: 0"><span style="display: block; font-weight: 500">{name}</span><span style="display: block; color: var(--text2); font-size: 12px">{label}</span></span></div></div></aside>')


# ---------------------------------------------------------------- conversation list

def avatar(ini, size=36, unknown=False):
    inner = svg('user', 18, 1.8, '#474747') if unknown else ini
    return (f'<span style="flex: 0 0 {size}px; height: {size}px; border-radius: 9999px; background: #e2e2e2; color: #1b1b1b; display: flex; '
            f'align-items: center; justify-content: center; font-weight: 600; font-size: {12 if size < 44 else 14}px">{inner}</span>')


def conv(ini, name, time, preview, chips, channel, selected=False, unread=False, branch=None, unknown=False, dev=False):
    bg = 'var(--neutral)' if selected else 'transparent'
    cur = ' aria-current="true"' if selected else ''
    weight = 600 if unread else 500
    dot = ('<span aria-label="Unread" style="flex: 0 0 8px; height: 8px; border-radius: 9999px; background: var(--accent)"></span>'
           if unread else '')
    lh = '; line-height: 1.6' if dev else ''
    meta = channel
    br = (f'<span style="color: var(--text2); font-weight: 400"> · {branch}</span>' if branch else '')
    return (f'<a href="#"{cur} style="display: flex; gap: 12px; padding: 12px; margin: 0 8px; border-radius: 10px; text-decoration: none; color: var(--text); background: {bg}">'
            f'{avatar(ini, unknown=unknown)}'
            f'<div style="flex: 1 1 auto; min-width: 0; display: flex; flex-direction: column; gap: 2px">'
            f'<div style="display: flex; align-items: center; gap: 8px"><span style="flex: 1 1 auto; min-width: 0; font-weight: {weight}; white-space: nowrap; overflow: hidden; text-overflow: ellipsis">{name}{br}</span>'
            f'{dot}<span style="flex: 0 0 auto; color: var(--text2); font-size: 12px; font-variant-numeric: tabular-nums">{time}</span></div>'
            f'<div style="color: var(--text2); white-space: nowrap; overflow: hidden; text-overflow: ellipsis{lh}">{preview}</div>'
            f'<div style="display: flex; flex-wrap: wrap; align-items: center; gap: 6px; margin-top: 4px">{"".join(chips)}'
            f'<span style="color: var(--text2); font-size: 12px">{meta}</span></div></div></a>')


def group(label, count):
    return (f'<div style="padding: 12px 20px 4px; font-size: 12px; font-weight: 600; color: var(--text2)">{label} '
            f'<span style="font-weight: 500">· {count}</span></div>')


def tabs(selected, needs, mine=None):
    out = []
    for key, label in (('all', 'All'), ('needs', f'Needs a person <span style="font-variant-numeric: tabular-nums">{needs}</span>'),
                       ('mine', 'Mine' if mine is None else f'{mine}')):
        on = key == selected
        bg = 'var(--neutral)' if on else 'transparent'
        ink = 'var(--text)' if on else 'var(--text2)'
        pressed = 'true' if on else 'false'
        out.append(f'<button type="button" aria-pressed="{pressed}" style="flex: 0 0 auto; white-space: nowrap; height: 28px; padding: 0 10px; border-radius: 10px; border: 0; background: {bg}; color: {ink}; font-size: 12px; font-weight: 500">{label}</button>')
    return out


def list_pane(body, selected_tab='all', needs=6, mine_label=None, filter_label='Filters', show_new=True, search=True, search_value=''):
    new = btn('New message', 'neutral', 32, 'pen') if show_new else ''
    s = ''
    if search:
        s = (f'<label style="display: flex; align-items: center; gap: 8px; height: 36px; box-sizing: border-box; padding: 0 12px; border-radius: 10px; border: 1px solid var(--line); background: var(--card); color: var(--text2)">'
             f'{svg("search", 16, 1.8)}<span style="position: absolute; width: 1px; height: 1px; overflow: hidden; clip: rect(0 0 0 0)">Search conversations</span>'
             f'<input type="text" placeholder="Search name, phone or message" value="{search_value}" style="flex: 1 1 auto; min-width: 0; border: 0; outline: 0; background: transparent; font: inherit; color: var(--text)"></label>')
    t = ''.join(tabs(selected_tab, needs, mine_label))
    return (f'<section aria-label="Conversations" style="flex: 0 0 356px; box-sizing: border-box; display: flex; flex-direction: column; background: var(--card); border-right: 1px solid var(--line); overflow: hidden">'
            f'<div style="padding: 20px 16px 8px; display: flex; flex-direction: column; gap: 12px">'
            f'<div style="display: flex; align-items: center; justify-content: space-between; gap: 8px"><h1 style="margin: 0; font-size: 24px; font-weight: 600; line-height: 1.25">Inbox</h1>{new}</div>'
            f'{s}<div style="display: flex; align-items: center; gap: 4px">{t}<span style="margin-left: auto"></span>'
            f'<button type="button" style="flex: 0 0 auto; display: inline-flex; align-items: center; gap: 6px; height: 28px; padding: 0 10px; border-radius: 10px; border: 0; background: transparent; color: var(--text2); font-size: 12px; font-weight: 500">{svg("filter", 14, 2)}{filter_label}</button></div></div>'
            f'<div style="flex: 1 1 auto; min-height: 0; overflow: hidden; display: flex; flex-direction: column; gap: 2px; padding-bottom: 12px">{body}</div></section>')


# ---------------------------------------------------------------- thread

def thread_header(name, sub, right):
    return (f'<header style="flex: 0 0 auto; display: flex; align-items: center; gap: 12px; min-height: 68px; box-sizing: border-box; padding: 12px 20px; background: var(--card); border-bottom: 1px solid var(--line)">'
            f'<div style="flex: 1 1 auto; min-width: 0"><h2 style="margin: 0; font-size: 17px; font-weight: 700; line-height: 1.35">{name}</h2>'
            f'<div style="color: var(--text2); font-size: 12px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis">{sub}</div></div>'
            f'<div style="flex: 0 0 auto; display: flex; align-items: center; gap: 8px">{right}</div></header>')


def day(label):
    return f'<div style="align-self: center; font-size: 12px; font-weight: 500; color: var(--text2); padding: 4px 0">{label}</div>'


def event(text, icon='spark', agent=False):
    color = 'var(--on-agent-muted)' if agent else 'var(--text2)'
    return (f'<div style="align-self: center; display: flex; align-items: center; gap: 6px; max-width: 86%; text-align: center; font-size: 12px; color: var(--text2)">'
            f'<span style="flex: 0 0 auto; color: {color}; display: inline-flex">{svg(icon, 14, 2)}</span><span>{text}</span></div>')


def msg_in(text, meta, dev=False, extra=''):
    lh = 'line-height: 1.6; ' if dev else ''
    return (f'<div style="align-self: flex-start; max-width: 76%; display: flex; flex-direction: column; gap: 4px">'
            f'<div style="{lh}padding: 10px 14px; border-radius: 12px 12px 12px 4px; background: var(--card); border: 1px solid var(--line)">{text}</div>{extra}'
            f'<div style="font-size: 12px; color: var(--text2)">{meta}</div></div>')


def msg_photo(meta):
    return (f'<div style="align-self: flex-start; display: flex; flex-direction: column; gap: 4px">'
            f'<div role="img" aria-label="Photo from the patient: her left cheek" style="width: 200px; height: 136px; border-radius: 12px 12px 12px 4px; background: #d9d4cf; border: 1px solid var(--line); display: flex; align-items: flex-end; padding: 8px; box-sizing: border-box">'
            f'<span style="display: inline-flex; align-items: center; gap: 4px; height: 20px; padding: 0 8px; border-radius: 9999px; background: rgba(255,255,255,0.9); font-size: 12px; font-weight: 500">{svg("image", 12, 2)}Photo</span></div>'
            f'<div style="font-size: 12px; color: var(--text2)">{meta}</div></div>')


def msg_agent(text, who, meta, dev=False, status_chip=''):
    lh = 'line-height: 1.6; ' if dev else ''
    return (f'<div style="align-self: flex-end; max-width: 76%; display: flex; flex-direction: column; align-items: flex-end; gap: 4px">'
            f'<div style="{lh}padding: 10px 14px; border-radius: 12px 12px 4px 12px; background: var(--agent-muted); color: var(--text)">{text}</div>'
            f'<div style="display: flex; flex-wrap: wrap; justify-content: flex-end; align-items: center; gap: 6px; font-size: 12px; color: var(--text2)">'
            f'<span style="display: inline-flex; align-items: center; gap: 4px; color: var(--on-agent-muted); font-weight: 500">{svg("spark", 12, 2)}{who}</span><span>{meta}</span>{status_chip}</div></div>')


def msg_person(text, who, meta, dev=False, status_chip=''):
    lh = 'line-height: 1.6; ' if dev else ''
    return (f'<div style="align-self: flex-end; max-width: 76%; display: flex; flex-direction: column; align-items: flex-end; gap: 4px">'
            f'<div style="{lh}padding: 10px 14px; border-radius: 12px 12px 4px 12px; background: #e2e2e2; color: var(--text)">{text}</div>'
            f'<div style="display: flex; flex-wrap: wrap; justify-content: flex-end; align-items: center; gap: 6px; font-size: 12px; color: var(--text2)"><span style="font-weight: 500; color: var(--text)">{who}</span><span>{meta}</span>{status_chip}</div></div>')


def card(head, title, body, actions, note=''):
    n = f'<p style="margin: 0; color: var(--text2); font-size: 12px">{note}</p>' if note else ''
    a = f'<div style="display: flex; flex-wrap: wrap; gap: 8px">{actions}</div>' if actions else ''
    return (f'<article style="align-self: stretch; padding: 16px 20px; border-radius: 12px; background: var(--card); border: 1px solid var(--line); display: flex; flex-direction: column; gap: 10px">'
            f'<div style="display: flex; flex-wrap: wrap; align-items: center; gap: 8px">{head}</div>'
            f'<h3 style="margin: 0; font-size: 17px; font-weight: 700; line-height: 1.35">{title}</h3>{body}{n}{a}</article>')


def p2(text):
    return f'<p style="margin: 0; color: var(--text2)">{text}</p>'


def meta_time(t):
    return f'<span style="margin-left: auto; color: var(--text2); font-size: 12px">{t}</span>'


def small(t):
    return f'<span style="color: var(--text2); font-size: 12px">{t}</span>'


def messages(items):
    return (f'<div style="flex: 1 1 auto; min-height: 0; overflow: hidden; padding: 20px 24px; display: flex; flex-direction: column; justify-content: flex-end; gap: 12px">'
            f'{"".join(items)}</div>')


def composer_locked(text, action=''):
    return (f'<div style="flex: 0 0 auto; display: flex; align-items: center; gap: 12px; min-height: 64px; box-sizing: border-box; padding: 12px 20px; background: var(--card); border-top: 1px solid var(--line)">'
            f'<span style="flex: 0 0 auto; color: var(--text2); display: inline-flex">{svg("lock", 16, 1.8)}</span>'
            f'<p style="flex: 1 1 auto; margin: 0; color: var(--text2)">{text}</p>{action}</div>')


def composer(text='', placeholder='Write a reply', channel_line='', send_label='Send', send_disabled=False, dev=False):
    lh = '; line-height: 1.6' if dev else ''
    val = (f'<div style="min-height: 44px{lh}">{text}</div>' if text else
           f'<div style="min-height: 44px; color: #6a6a6a">{placeholder}</div>')
    return (f'<div style="flex: 0 0 auto; padding: 12px 16px; background: var(--card); border-top: 1px solid var(--line); display: flex; flex-direction: column; gap: 8px">'
            f'<div role="textbox" aria-multiline="true" aria-label="Reply" style="padding: 10px 12px; border-radius: 10px; border: 1px solid rgba(0,0,0,0.16); background: var(--card)">{val}</div>'
            f'<div style="display: flex; align-items: center; gap: 8px">{btn("Templates", "neutral", 32, "template")}{iconbtn("clip", "Attach a file")}'
            f'<span style="margin-left: auto; color: var(--text2); font-size: 12px">{channel_line}</span>{btn(send_label, "primary", 36, disabled=send_disabled)}</div></div>')


def thread_pane(header, msgs, comp, overlay=''):
    return (f'<section aria-label="Conversation" style="flex: 1 1 auto; min-width: 0; position: relative; display: flex; flex-direction: column; background: var(--body)">'
            f'{header}{msgs}{comp}{overlay}</section>')


def centre(icon, tone, title, text, actions=''):
    bg, ink = {'red': ('#ffc4be', '#76000c'), 'gray': ('#e2e2e2', '#1b1b1b'), 'green': ('#bce0bb', '#00490b')}[tone]
    a = f'<div style="display: flex; flex-wrap: wrap; justify-content: center; gap: 8px">{actions}</div>' if actions else ''
    return (f'<div style="display: flex; flex-direction: column; align-items: center; text-align: center; gap: 8px; padding: 28px 24px">'
            f'<div style="width: 40px; height: 40px; border-radius: 9999px; background: {bg}; color: {ink}; display: flex; align-items: center; justify-content: center">{svg(icon, 18, 2)}</div>'
            f'<div style="font-weight: 600; font-size: 17px">{title}</div><div style="color: var(--text2); max-width: 360px">{text}</div>{a}</div>')


def blank_thread(inner):
    return (f'<section aria-label="Conversation" style="flex: 1 1 auto; min-width: 0; display: flex; align-items: center; justify-content: center; background: var(--body)">{inner}</section>')


# ---------------------------------------------------------------- patient panel

def panel(ini, name, sub, actions, sections, link='Open record'):
    secs = ''.join(sections)
    return (f'<aside aria-label="Patient" style="flex: 0 0 312px; box-sizing: border-box; padding: 20px; background: var(--card); border-left: 1px solid var(--line); display: flex; flex-direction: column; gap: 20px; overflow: hidden">'
            f'<div style="display: flex; gap: 12px; align-items: center">{avatar(ini, 44)}<div style="min-width: 0">'
            f'<div style="font-size: 17px; font-weight: 700; line-height: 1.35">{name}</div><div style="color: var(--text2); font-size: 12px">{sub}</div></div></div>'
            f'<div style="display: flex; flex-wrap: wrap; gap: 8px">{actions}</div>{secs}'
            f'<a href="#" style="margin-top: auto; font-weight: 500">{link}</a></aside>')


def sec(title, rows):
    r = ''.join(rows)
    return (f'<section style="display: flex; flex-direction: column; gap: 8px"><h3 style="margin: 0; font-size: 14px; font-weight: 600">{title}</h3>{r}</section>')


def kv(k, v):
    return (f'<div style="display: flex; gap: 12px; align-items: baseline"><div style="flex: 0 0 92px; color: var(--text2); font-size: 12px">{k}</div>'
            f'<div style="flex: 1 1 auto; min-width: 0">{v}</div></div>')


def consent(channel, kind, label):
    return (f'<div style="display: flex; align-items: center; gap: 8px"><span style="flex: 1 1 auto">{channel}</span>{chip(label, kind)}</div>')


def panel_skeleton():
    rows = ''.join(f'<div style="display: flex; flex-direction: column; gap: 8px">{sk("40%", 14)}{sk("90%", 12)}{sk("70%", 12)}</div>' for _ in range(4))
    return (f'<aside aria-label="Patient" aria-busy="true" style="flex: 0 0 312px; box-sizing: border-box; padding: 20px; background: var(--card); border-left: 1px solid var(--line); display: flex; flex-direction: column; gap: 20px">'
            f'<div style="display: flex; gap: 12px; align-items: center">{sk("44px", 44, 9999)}<div style="flex: 1 1 auto; display: flex; flex-direction: column; gap: 6px">{sk("60%", 16)}{sk("80%", 12)}</div></div>'
            f'<div style="display: flex; gap: 8px">{sk("56px", 32, 10)}{sk("88px", 32, 10)}{sk("72px", 32, 10)}</div>{rows}</aside>')


def banner(strong, text, link):
    return (f'<div role="status" style="flex: 0 0 auto; display: flex; align-items: center; gap: 12px; padding: 12px 20px; background: #fae19e; color: #4b3900">'
            f'<div style="flex: 1 1 auto"><span style="font-weight: 600">{strong}</span> {text}</div>'
            f'<a href="#" style="flex: 0 0 auto; white-space: nowrap; color: #4b3900; font-weight: 600">{link}</a></div>')


# ---------------------------------------------------------------- board

def board(title, role, badge, panes, top='', cover='', active='Inbox', h=None):
    hh = h or H
    import os, json
    if os.environ.get('MEASURE'):
        hh = 3200
    elif os.path.exists('heights.json'):
        hh = json.load(open('heights.json')).get(title, hh)
    return f'''<!doctype html>
<html lang="en">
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
a{{color:#000000}}a:hover{{color:#474747}}
button{{font:inherit;cursor:pointer}}
button:disabled{{cursor:default}}
</style>
</helmet>
<div style="--body: #f1f1f1; --card: #ffffff; --line: rgba(0,0,0,0.08); --text: #000000; --text2: #474747; --accent: #1b1b1b; --neutral: rgba(0,0,0,0.06); --agent: #7B2FF7; --agent-muted: #F1EAFF; --on-agent-muted: #5A1FCF; position: relative; display: flex; height: {hh}px; overflow: hidden; background: var(--body); color: var(--text); font-family: 'Figtree', 'Noto Sans Devanagari', -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, Helvetica, Arial, sans-serif; font-size: 14px; line-height: 1.45">{sidebar(role, badge, active)}<main style="flex: 1 1 auto; min-width: 0; display: flex; flex-direction: column">{top}<div style="flex: 1 1 auto; min-height: 0; display: flex">{panes}</div></main>{cover}</div>
</x-dc>
<script type="text/x-dc" data-dc-script data-props='{{"$preview":{{"width":1440,"height":{hh}}}}}'>
class Component extends DCLogic {{
renderVals() {{
return {{}};
}}
}}
</script>
</body>
</html>
'''

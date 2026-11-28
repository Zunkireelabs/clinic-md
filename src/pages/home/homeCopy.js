// Home copy that is built from data (CMD-76). Wording comes from the boards; nothing here is a number or a name of its own.
export const homeRole = (role) => ({ staff: 'front_desk', manager: 'manager', practitioner: 'practitioner', admin: 'owner', admin_viewer: 'owner' }[role] || 'front_desk');

const kathmanduHour = (now) => Number(new Intl.DateTimeFormat('en-GB', { hour: '2-digit', hourCycle: 'h23', timeZone: 'Asia/Kathmandu' }).format(now));

export const greetingWord = (now = new Date()) => { const h = kathmanduHour(now); return h < 12 ? 'Good morning' : h < 17 ? 'Good afternoon' : 'Good evening'; };

// "Dr. Sharma" for a practitioner or owner whose name starts with Dr; otherwise the first name (boards: "Anita", "Suresh", "Dr. Sharma").
export const greetingName = (fullName = '', role) => {
  const parts = fullName.trim().split(/\s+/).filter(Boolean);
  if (!parts.length) return '';
  if (parts[0].replace('.', '').toLowerCase() === 'dr' && parts.length > 1) return `Dr. ${parts[parts.length - 1]}`;
  return role === 'practitioner' && parts.length > 1 ? `Dr. ${parts[parts.length - 1]}` : parts[0];
};

export const dateLabel = (now = new Date()) => new Intl.DateTimeFormat('en-GB', { weekday: 'long', day: 'numeric', month: 'long', timeZone: 'Asia/Kathmandu' }).format(now);

const plural = (n, one, many) => `${n} ${n === 1 ? one : many}`;

// The line under the greeting. Parts that failed to load (null) are left out, never shown as 0 (boards: Error).
export function countLine({ role, now, counts, needsCount, branchName }) {
  const parts = [dateLabel(now)];
  if (role === 'manager' && branchName) parts.push(branchName);
  if (role === 'owner' && counts?.branches != null) parts.push(plural(counts.branches, 'branch', 'branches'));
  if (counts) {
    if (role === 'practitioner') parts.push(plural(counts.my_patients_today ?? counts.patients_today, 'patient', 'patients') + ' today');
    else if (role === 'front_desk') parts.push(plural(counts.patients_today, 'patient', 'patients') + ' today');
    else parts.push(plural(counts.bookings_today, 'booking', 'bookings') + ' today');
  }
  if (role === 'practitioner') {
    if (counts?.notes_to_sign != null) parts.push(plural(counts.notes_to_sign, 'note', 'notes') + ' to sign');
  } else if (needsCount != null) {
    parts.push(needsCount === 0 ? 'nothing needs you' : `${plural(needsCount, 'thing needs', 'things need')} you`);
  }
  return parts.join(' · ');
}

// Header number: null/undefined value = hide it (never 0% for "no data").
export function numberLabel(role, number, branches = false) {
  if (!number || number.value == null) return null;
  const title = role === 'practitioner' ? 'Notes signed the same day'
    : role === 'owner' ? `Handled by agents${branches ? ', all branches' : ''}` : 'Handled by agents this week';
  const delta = number.previous == null ? null : number.value >= number.previous ? `Up from ${number.previous}%` : `Down from ${number.previous}%`;
  return { title, value: `${number.value}%`, delta };
}

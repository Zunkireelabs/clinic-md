import React, { useEffect, useState } from 'react';
import { Drawer, DrawerHeader } from '@astryxdesign/core/Drawer';
import { Selector } from '@astryxdesign/core/Selector';
import { Switch } from '@astryxdesign/core/Switch';
import { TextInput } from '@astryxdesign/core/TextInput';
import { Button } from '@astryxdesign/core/Button';
import { Text } from '@astryxdesign/core/Text';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { useToast } from '@astryxdesign/core/Toast';
import { runAction } from '../../../services/actions';
import { actionError } from './peopleCopy';

// Edit profile (board TeamPerson*, "Edit profile"). A profile: name, title, gender, specialties, takes bookings. A login with no profile: name and phone only.
// A phone is saved on the person's login, so a profile with no login has none to edit (dentists is readable by anon).
const GENDERS = [{ value: 'Female', label: 'Female' }, { value: 'Male', label: 'Male' }];
const split = (s) => s.split(',').map((x) => x.trim()).filter(Boolean);

export default function EditProfileDrawer({ person, isOpen, onClose, onDone }) {
  const toast = useToast();
  const [name, setName] = useState('');
  const [title, setTitle] = useState('');
  const [gender, setGender] = useState(null);
  const [spec, setSpec] = useState('');
  const [phone, setPhone] = useState('');
  const [takes, setTakes] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(null);
  const profile = person?.person_kind === 'profile';
  useEffect(() => {
    if (!isOpen || !person) return;
    setName(person.name || ''); setTitle(person.title || ''); setGender(person.gender || null); setSpec((person.specialties || []).join(', '));
    setPhone(person.phone || ''); setTakes(person.takes_bookings !== false); setError(null);
  }, [isOpen, person]);
  if (!person) return null;
  const ready = Boolean(name.trim() && (!profile || gender));

  const submit = async () => {
    setBusy(true); setError(null);
    const base = profile ? { dentistId: person.dentist_id } : { userId: person.user_id };
    const fields = { name: name.trim(), phone: person.has_login && phone.trim() ? phone.trim() : null };
    const r = await runAction('team.update_profile', profile
      ? { ...base, ...fields, title: title.trim(), gender, specialties: split(spec), takesBookings: takes }
      : { ...base, ...fields });
    setBusy(false);
    if (!r.ok) { setError(actionError(r.error, 'Could not save. Nothing was changed.')); return; }
    toast({ body: 'Profile saved' });
    onDone?.(r); onClose?.();
  };

  return (
    <Drawer isOpen={isOpen} onOpenChange={(o) => { if (!o) onClose?.(); }} label="Edit profile" width={440}>
      <DrawerHeader title="Edit profile" onOpenChange={(o) => { if (!o) onClose?.(); }} />
      <VStack gap={4} style={{ padding: '8px 0' }}>
        <TextInput label="Full name" value={name} onChange={setName} isRequired maxLength={120} />
        {profile ? <TextInput label="Job title" value={title} onChange={setTitle} placeholder="Dentist" isOptional maxLength={80} /> : null}
        {profile ? <Selector label="Gender" options={GENDERS} value={gender} onChange={(v) => v && setGender(v)} isRequired /> : null}
        {profile ? <TextInput label="Specialties" value={spec} onChange={setSpec} description="Separate with commas" placeholder="Orthodontics, Braces" isOptional /> : null}
        {person.has_login ? <TextInput label="Phone" value={phone} onChange={setPhone} placeholder="+977 98…" isOptional /> : null}
        {profile ? <Switch label="Takes bookings" description="Turning this off is refused while they have bookings from today on." value={takes} onChange={setTakes} /> : null}
        {error ? <Text color="critical" role="alert">{error}</Text> : null}
        <HStack gap={2} justify="end">
          <Button variant="secondary" label="Cancel" onClick={onClose} isDisabled={busy} />
          <Button variant="primary" label="Save" onClick={submit} isLoading={busy} isDisabled={!ready} />
        </HStack>
      </VStack>
    </Drawer>
  );
}

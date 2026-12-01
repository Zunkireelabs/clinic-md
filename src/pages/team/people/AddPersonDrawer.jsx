import React, { useEffect, useState } from 'react';
import { Drawer, DrawerHeader } from '@astryxdesign/core/Drawer';
import { Selector } from '@astryxdesign/core/Selector';
import { Switch } from '@astryxdesign/core/Switch';
import { TextInput } from '@astryxdesign/core/TextInput';
import { Button } from '@astryxdesign/core/Button';
import { Text } from '@astryxdesign/core/Text';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { useToast } from '@astryxdesign/core/Toast';
import { useBranch } from '../../../contexts/BranchContext';
import { runAction } from '../../../services/actions';
import { actionError } from './peopleCopy';
import { isOverallBranch } from '../../../services/api';

// Add person (board TeamAdd), cut down by the lead: a person WITHOUT a login (no email, no access level, no invite, no phone: dentists is readable by anon), plus the Gender
// the column requires. "Takes bookings" gives a calendar column; off = Support (an assistant, say).
const GENDERS = [{ value: 'Female', label: 'Female' }, { value: 'Male', label: 'Male' }];

export default function AddPersonDrawer({ isOpen, onClose, onDone }) {
  const toast = useToast();
  const { branchId, branches } = useBranch();
  const fixed = branchId && !isOverallBranch(branchId) ? branchId : null;
  const [name, setName] = useState('');
  const [title, setTitle] = useState('');
  const [gender, setGender] = useState(null);
  const [branch, setBranch] = useState(null);
  const [takes, setTakes] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(null);
  useEffect(() => { if (isOpen) { setName(''); setTitle(''); setGender(null); setBranch(fixed); setTakes(true); setError(null); } }, [isOpen, fixed]);
  const options = (branches || []).map((b) => ({ value: b.id, label: b.name }));
  const ready = Boolean(name.trim() && gender && branch);

  const submit = async () => {
    setBusy(true); setError(null);
    const r = await runAction('team.add_person', { name: name.trim(), branchId: branch, title: title.trim() || null, gender, takesBookings: takes });
    setBusy(false);
    if (!r.ok) { setError(actionError(r.error, 'Could not add. Nothing was changed.')); return; }
    toast({ body: `${name.trim()} added` });
    onDone?.(r); onClose?.();
  };

  return (
    <Drawer isOpen={isOpen} onOpenChange={(o) => { if (!o) onClose?.(); }} label="Add person" width={440}>
      <DrawerHeader title="Add person" onOpenChange={(o) => { if (!o) onClose?.(); }} />
      <VStack gap={4} style={{ padding: '8px 0' }}>
        <Text color="secondary">They are added without a login. Sign-in invites come later.</Text>
        <TextInput label="Full name" value={name} onChange={setName} isRequired maxLength={120} />
        <TextInput label="Job title" value={title} onChange={setTitle} placeholder="Dentist" isOptional maxLength={80} />
        <Selector label="Gender" options={GENDERS} value={gender} onChange={(v) => v && setGender(v)} isRequired placeholder="Choose" />
        {fixed ? null : <Selector label="Branch" options={options} value={branch} onChange={(v) => v && setBranch(v)} isRequired placeholder="Choose a branch" />}
        <Switch label="Takes bookings" description="Gets a calendar column. Switch off for support staff such as an assistant." value={takes} onChange={setTakes} />
        {error ? <Text color="critical" role="alert">{error}</Text> : null}
        <HStack gap={2} justify="end">
          <Button variant="secondary" label="Cancel" onClick={onClose} isDisabled={busy} />
          <Button variant="primary" label="Add person" onClick={submit} isLoading={busy} isDisabled={!ready} />
        </HStack>
      </VStack>
    </Drawer>
  );
}

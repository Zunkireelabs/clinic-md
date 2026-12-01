import React, { useEffect, useState } from 'react';
import { Dialog, DialogHeader } from '@astryxdesign/core/Dialog';
import { Button } from '@astryxdesign/core/Button';
import { Text } from '@astryxdesign/core/Text';
import { HStack, VStack } from '@astryxdesign/core/Stack';
import { resetPin } from '../../../services/teamApi';
import { actionError } from './peopleCopy';

// Reset PIN (board TeamPin). OWNER only (the database refuses anyone else). Two steps so a stray click never changes a PIN: confirm, then the new temporary PIN is shown ONCE.
// The PIN lives only in this component's state while the dialog is open; it is never stored, logged or put in the URL. After 5 wrong tries a PIN locks for 15 minutes (022).
// The board's "works once, then she picks her own" is not true yet (a follow-up adds it), so it is not said.
export default function ResetPinDialog({ person, isOpen, onClose }) {
  const [step, setStep] = useState('ask'); // ask | shown
  const [pin, setPin] = useState(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(null);
  useEffect(() => { if (!isOpen) { setStep('ask'); setPin(null); setError(null); } }, [isOpen]);
  if (!person) return null;
  const go = async () => {
    setBusy(true); setError(null);
    const r = await resetPin(person.user_id);
    setBusy(false);
    if (r.error || !r.pin) { setError(actionError(r.error, 'Could not reset the PIN. Nothing was changed.')); return; }
    setPin(r.pin); setStep('shown');
  };
  const close = () => { setPin(null); onClose?.(); };
  return (
    <Dialog isOpen={isOpen} onOpenChange={(o) => { if (!o) close(); }} width={460}>
      <DialogHeader title={step === 'shown' ? `Temporary PIN for ${person.name}` : `Reset ${person.name}’s PIN?`} onOpenChange={(o) => { if (!o) close(); }} />
      <VStack gap={3} style={{ padding: '8px 0' }}>
        {step === 'ask' ? (
          <>
            <Text>This sets a new random 4-digit PIN for {person.name}. Their old PIN stops working straight away. The reset is logged, without the PIN.</Text>
            {error ? <Text color="critical" role="alert">{error}</Text> : null}
            <HStack gap={2} justify="end"><Button variant="secondary" label="Cancel" onClick={close} isDisabled={busy} /><Button variant="primary" label="Reset PIN" onClick={go} isLoading={busy} /></HStack>
          </>
        ) : (
          <>
            <Text>Give this temporary PIN to {person.name} in person.</Text>
            <div style={{ textAlign: 'center', fontSize: 40, fontWeight: 600, letterSpacing: 12, fontVariantNumeric: 'tabular-nums', padding: '12px 0' }} aria-label="Temporary PIN">{pin}</div>
            <Text type="caption" color="secondary">You won’t see it again. It isn’t stored anywhere we can read, and the reset is logged. After 5 wrong tries the PIN locks for 15 minutes.</Text>
            <HStack justify="end"><Button variant="primary" label="Done" onClick={close} /></HStack>
          </>
        )}
      </VStack>
    </Dialog>
  );
}

import React from 'react';
import { useParams } from 'react-router-dom';
import AppShell from '../../components/ui/AppShell';
import { useShellHeader } from '../../hooks/useShellHeader';
import { AIAssistantPanel } from '../../components/ui/AIAssistant';

/** Every /:org/team/* page lives in the app shell (sidebar, header, assistant); Routes wraps each Team page in this. */
export default function TeamShell({ children }) {
  const { orgSlug } = useParams();
  const { header, assistantOpen } = useShellHeader(orgSlug);
  return <AppShell variant="page" header={header} aside={<AIAssistantPanel />} asideOpen={assistantOpen}>{children}</AppShell>;
}

import React from 'react';
import { useParams } from 'react-router-dom';
import AppShell from '../../components/ui/AppShell';
import { useShellHeader } from '../../hooks/useShellHeader';
import { useBranch } from '../../contexts/BranchContext';
import { AIAssistantPanel } from '../../components/ui/AIAssistant';

/** Every /:org/team/* page and Agents -> Activity lives in the app shell (sidebar, header, assistant); Routes wraps each Team page in this. */
export default function TeamShell({ children }) {
  const { orgSlug } = useParams();
  const { header, assistantOpen } = useShellHeader(orgSlug);
  const { loading } = useBranch(); // a direct load has no branch yet: pages would read branchId null ("all branches") and query with it
  return <AppShell variant="page" header={header} aside={<AIAssistantPanel />} asideOpen={assistantOpen}>{loading ? null : children}</AppShell>;
}

// The More page on phones (CMD-151, board PhoneMoreOwner): account card, the pages that are not tabs, Settings, Assistant, Sign out.
import React from 'react';
import { Link } from 'react-router-dom';
import Icon from 'components/AppIcon';
import { useAuth } from 'contexts/AuthContext';
import { itemHref } from 'navigation/newShellRegistry';

const ROLE_LABELS = { admin: 'Owner', admin_viewer: 'Owner (view only)', practitioner: 'Practitioner', manager: 'Manager', staff: 'Front desk' };
const initials = (name = '') => name.trim().split(/\s+/).filter(Boolean).map((p) => p[0]).slice(0, 2).join('').toUpperCase() || '?';
const rowStyle = { display: 'flex', alignItems: 'center', gap: 14, padding: '12px 16px', minHeight: 68, width: '100%', boxSizing: 'border-box', textDecoration: 'none', color: 'var(--color-text-primary)', background: 'transparent', border: 0, borderTop: '1px solid var(--color-border)', textAlign: 'left', font: 'inherit', cursor: 'pointer' };

const Row = ({ icon, label, note, to, onClick }) => {
  const inner = (<><Icon name={icon} size={22} strokeWidth={1.8} /><span style={{ flex: '1 1 auto' }}><span style={{ display: 'block', fontWeight: 500 }}>{label}</span>{note && <span style={{ display: 'block', color: 'var(--color-text-secondary)', fontSize: 14 }}>{note}</span>}</span>{to && <Icon name="ChevronRight" size={18} />}</>);
  return to ? <Link to={to} style={rowStyle}>{inner}</Link> : <button type="button" onClick={onClick} style={rowStyle}>{inner}</button>;
};

const MorePage = ({ more, basePath, onToggleAssistant }) => {
  const { profile, signOut } = useAuth();
  const name = profile?.full_name || 'Account';
  const settings = more.find((i) => i.id === 'settings');
  const rest = more.filter((i) => i !== settings);
  const group = { margin: '0 -16px', background: 'var(--color-surface)', borderBottom: '1px solid var(--color-border)' };
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 16, padding: 16, minHeight: '100%', boxSizing: 'border-box', background: 'var(--color-background-body)' }}>
      <h1 style={{ margin: 0, fontSize: 24, fontWeight: 600 }}>More</h1>
      <div style={{ display: 'flex', alignItems: 'center', gap: 12, padding: 16, borderRadius: 12, background: 'var(--color-surface)', border: '1px solid var(--color-border)' }}>
        <span aria-hidden style={{ flex: '0 0 44px', height: 44, borderRadius: 9999, background: 'var(--color-border)', display: 'flex', alignItems: 'center', justifyContent: 'center', fontWeight: 600 }}>{initials(name)}</span>
        <span style={{ minWidth: 0 }}>
          <span style={{ display: 'block', fontWeight: 600 }}>{name}</span>
          <span style={{ display: 'block', color: 'var(--color-text-secondary)', fontSize: 14 }}>{ROLE_LABELS[profile?.role] || 'Staff'}{profile?.organizations?.name ? ` · ${profile.organizations.name}` : ''}</span>
        </span>
      </div>
      {(rest.length > 0 || onToggleAssistant) && (
        <div style={group}>
          {rest.map((i) => <Row key={i.id} icon={i.icon} label={i.label} to={itemHref(i, basePath.endsWith('/dashboard') ? basePath.split('/')[1] : null, basePath)} />)}
          {onToggleAssistant && <Row icon="Sparkles" label="Assistant" onClick={onToggleAssistant} />}
        </div>
      )}
      {settings && (
        <div style={group}>
          <Row icon={settings.icon} label={settings.label} note="Clinic, channels, AI and privacy, audit log" to={`${basePath}?view=${settings.view}`} />
        </div>
      )}
      <button type="button" onClick={() => signOut()} style={{ height: 44, borderRadius: 10, border: 0, background: 'var(--color-background-gray)', color: 'var(--color-text-primary)', fontWeight: 500, cursor: 'pointer' }}>Sign out</button>
    </div>
  );
};

export default MorePage;

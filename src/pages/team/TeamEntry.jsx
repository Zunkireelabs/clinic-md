import React from 'react';
import { Navigate, useParams } from 'react-router-dom';
import { useAuth } from '../../contexts/AuthContext';

/** /:org/team forwards: managers, the owner and read-only viewers to the schedule, everyone else to their own work. */
export default function TeamEntry() {
  const { orgSlug } = useParams();
  const { profile } = useAuth();
  if (!profile) return null;
  return <Navigate to={`/${orgSlug}/team/${['manager', 'admin', 'admin_viewer'].includes(profile.role) ? 'schedule' : 'me'}`} replace />;
}

-- migration-042-dentist-exclusion-constraint-rollback: drops bookings_dentist_no_overlap. btree_gist is left installed
-- (dropping an extension used only by this constraint is safe, but a race with a concurrent migration that also needs
-- it is not worth the risk for a rollback).
BEGIN;

ALTER TABLE public.bookings DROP CONSTRAINT IF EXISTS bookings_dentist_no_overlap;

DELETE FROM public.schema_migrations WHERE version = '042';

COMMIT;

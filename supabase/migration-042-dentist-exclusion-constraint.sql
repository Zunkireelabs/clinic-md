-- migration-042-dentist-exclusion-constraint (CMD ticket pending — practitioner double-booking guard was dead code: the
-- `createBooking` DENTIST_CONFLICT handler in src/services/api.js catches Postgres 23P01, but no exclusion constraint
-- existed to ever raise it. Chair capacity has its own trigger (check_chair_capacity); dentists had nothing.
-- Rollback: migration-042-dentist-exclusion-constraint-rollback.sql (drops the constraint; btree_gist is left installed).
-- Run migration-042-preflight.sql first: CREATE of this constraint fails outright (whole migration rolls back) if any
-- two active bookings for the same dentist already overlap. They do on the stock local seed data, and plausibly in
-- prod (the measured Kabita Lama double-booking in docs/qa/CMD-226/measure-table.md is exactly this). Resolving
-- those conflicts is a business call (which booking is wrong) that a human must make before this can be applied.
BEGIN;

-- Needed so the exclusion constraint below can use `=` on a uuid column alongside a GiST range operator.
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- Same overlap test as check_chair_capacity (tstzrange(start_datetime, end_datetime) &&), scoped to dentist_id instead
-- of chair_id, and skipping Cancelled/No Show the same way that trigger does. A dentist with no bookings in that range
-- is unaffected; NULL dentist_id rows are excluded entirely by the WHERE clause (no dentist assigned yet).
ALTER TABLE public.bookings
    ADD CONSTRAINT bookings_dentist_no_overlap
    EXCLUDE USING gist (
        dentist_id WITH =,
        tstzrange(start_datetime, end_datetime) WITH &&
    )
    WHERE (dentist_id IS NOT NULL AND status NOT IN ('Cancelled', 'No Show'));

INSERT INTO public.schema_migrations (version, name) VALUES ('042', 'dentist-exclusion-constraint') ON CONFLICT DO NOTHING;

COMMIT;

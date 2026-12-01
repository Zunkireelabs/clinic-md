-- migration-041-rollback (CMD-216): drops booking_history, act_booking_check_in(_undo) and bookings.arrived_at.
-- DATA LOSS: every arrived_at value is dropped. The action_log rows 'booking.check_in' / 'booking.check_in_undo' stay (append-only); they simply no longer have a function behind them.
BEGIN;

DROP FUNCTION IF EXISTS public.booking_history(uuid);
DROP FUNCTION IF EXISTS public.act_booking_check_in_undo(uuid, jsonb);
DROP FUNCTION IF EXISTS public.act_booking_check_in(uuid, jsonb);
ALTER TABLE public.bookings DROP COLUMN IF EXISTS arrived_at;

DELETE FROM public.schema_migrations WHERE version = '041';

COMMIT;

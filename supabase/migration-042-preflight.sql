-- migration-042-preflight.sql: READ-ONLY. Run before migration-042 (in prod: by the owner). The exclusion constraint it
-- adds cannot be created (Postgres ERROR, whole migration rolls back) while any two bookings for the same dentist
-- already overlap and neither is Cancelled, No Show or Completed (Sadin's call: Completed overlaps stay as history).
-- This lists every remaining such pair so a human can reschedule or cancel one side first.
\echo == OVERLAPPING NON-COMPLETED ACTIVE BOOKINGS PER DENTIST (count; 0 means migration-042 can apply cleanly)
SELECT count(*) AS conflicting_pairs
  FROM public.bookings b1 JOIN public.bookings b2
    ON b1.dentist_id = b2.dentist_id AND b1.id < b2.id
    AND tstzrange(b1.start_datetime, b1.end_datetime) && tstzrange(b2.start_datetime, b2.end_datetime)
 WHERE b1.dentist_id IS NOT NULL
   AND b1.status NOT IN ('Cancelled', 'No Show', 'Completed') AND b2.status NOT IN ('Cancelled', 'No Show', 'Completed');

\echo == EVERY CONFLICTING PAIR (dentist | booking 1 | booking 2, each with status/time/customer)
SELECT b1.dentist_id,
       b1.id AS booking_1_id, b1.status AS b1_status, b1.start_datetime AS b1_start, b1.end_datetime AS b1_end, b1.customer_name AS b1_customer,
       b2.id AS booking_2_id, b2.status AS b2_status, b2.start_datetime AS b2_start, b2.end_datetime AS b2_end, b2.customer_name AS b2_customer
  FROM public.bookings b1 JOIN public.bookings b2
    ON b1.dentist_id = b2.dentist_id AND b1.id < b2.id
    AND tstzrange(b1.start_datetime, b1.end_datetime) && tstzrange(b2.start_datetime, b2.end_datetime)
 WHERE b1.dentist_id IS NOT NULL
   AND b1.status NOT IN ('Cancelled', 'No Show', 'Completed') AND b2.status NOT IN ('Cancelled', 'No Show', 'Completed')
 ORDER BY b1.dentist_id, b1.start_datetime;

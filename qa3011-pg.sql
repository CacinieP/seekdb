-- PostgreSQL reference. Run with psql -X -v ON_ERROR_STOP=1 on a fresh disposable PG16 instance.
BEGIN;
CREATE ROLE qa3011_owner;
CREATE ROLE qa3011_caller;
CREATE SCHEMA fn3011 AUTHORIZATION qa3011_owner;
GRANT USAGE ON SCHEMA fn3011 TO qa3011_caller;
SET LOCAL search_path = fn3011, pg_catalog;
SET ROLE qa3011_owner;
CREATE TABLE sec_secret(val int, multiplier int);
INSERT INTO sec_secret VALUES (42, 5);
CREATE FUNCTION sec_read() RETURNS int LANGUAGE sql RETURN (SELECT val FROM sec_secret);
CREATE FUNCTION sec_atomic(v int) RETURNS int LANGUAGE sql BEGIN ATOMIC SELECT multiplier * val FROM sec_secret WHERE val=v; END;
CREATE FUNCTION sec_inc(v int) RETURNS int LANGUAGE sql IMMUTABLE RETURN v + 1;
CREATE FUNCTION sec_div(v int) RETURNS int LANGUAGE sql RETURN 10 / v;
CREATE FUNCTION sec_who() RETURNS text LANGUAGE sql RETURN current_user::text;
RESET ROLE;
CREATE TEMP VIEW qa3011_snapshot AS
  SELECT p.oid, p.proargtypes::text AS args, p.prorettype, p.prosqlbody::text AS body,
         d.classid, d.objid, d.objsubid, d.refclassid, d.refobjid, d.refobjsubid, d.deptype
    FROM pg_proc p JOIN pg_depend d
      ON (d.classid='pg_proc'::regclass AND d.objid=p.oid)
      OR (d.refclassid='pg_proc'::regclass AND d.refobjid=p.oid)
   WHERE p.pronamespace='fn3011'::regnamespace;
CREATE TEMP TABLE qa3011_before AS SELECT * FROM qa3011_snapshot;
CREATE TEMP VIEW qa3011_delta AS
   (SELECT * FROM qa3011_before EXCEPT ALL SELECT * FROM qa3011_snapshot)
   UNION ALL
   (SELECT * FROM qa3011_snapshot EXCEPT ALL SELECT * FROM qa3011_before);
SELECT pg_get_functiondef('sec_read()'::regprocedure),pg_get_functiondef('sec_atomic(int)'::regprocedure);
SET ROLE qa3011_caller;
DO $$
BEGIN
  ASSERT sec_who() = 'qa3011_caller';
  BEGIN PERFORM sec_read(); RAISE EXCEPTION 'expected insufficient_privilege';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN ALTER FUNCTION sec_read() SECURITY DEFINER; RAISE EXCEPTION 'expected insufficient_privilege';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
SET ROLE qa3011_owner;
ALTER FUNCTION sec_read() SECURITY DEFINER;
ALTER FUNCTION sec_atomic(int) SECURITY DEFINER;
ALTER FUNCTION sec_div(int) SECURITY DEFINER;
ALTER FUNCTION sec_who() SECURITY DEFINER;
RESET ROLE;
SELECT pg_get_functiondef('sec_read()'::regprocedure),pg_get_functiondef('sec_atomic(int)'::regprocedure);
DO $$ BEGIN ASSERT NOT EXISTS (SELECT * FROM qa3011_delta); END $$;
SET ROLE qa3011_caller;
DO $$
BEGIN
  ASSERT sec_who() = 'qa3011_owner' AND current_user = 'qa3011_caller';
  ASSERT sec_read() = 42 AND sec_atomic(42) = 210;
  BEGIN PERFORM sec_div(0); RAISE EXCEPTION 'expected division_by_zero';
  EXCEPTION WHEN division_by_zero THEN NULL; END;
  ASSERT current_user = 'qa3011_caller';
END $$;
RESET ROLE;
SET ROLE qa3011_owner;
ALTER FUNCTION sec_read() SECURITY INVOKER;
ALTER FUNCTION sec_atomic(int) SECURITY INVOKER;
ALTER FUNCTION sec_div(int) SECURITY INVOKER;
ALTER FUNCTION sec_who() SECURITY INVOKER;
RESET ROLE;
DO $$ BEGIN ASSERT NOT EXISTS (SELECT * FROM qa3011_delta); END $$;
SELECT pg_get_functiondef('sec_read()'::regprocedure),pg_get_functiondef('sec_atomic(int)'::regprocedure);
SET ROLE qa3011_owner;
CREATE TABLE qa3011_refs(v int CHECK (sec_inc(v)>0),g int GENERATED ALWAYS AS (sec_inc(v)) STORED);
CREATE INDEX qa3011_ix ON qa3011_refs(sec_inc(v));
INSERT INTO qa3011_refs(v) VALUES (1);
ALTER FUNCTION sec_inc(int) SECURITY DEFINER;
INSERT INTO qa3011_refs(v) VALUES (2);
DO $$ BEGIN ASSERT (SELECT sum(g) FROM qa3011_refs) = 5; END $$;
SELECT v,g FROM qa3011_refs ORDER BY v;
RESET ROLE;
ROLLBACK;

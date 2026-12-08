\set ON_ERROR_STOP on
begin;
\ir schema.sql
\ir access.sql
\ir finance.sql
\ir operations.sql
\ir services.sql
\ir admin.sql
commit;

-- Run once by the superuser: psql -v owner_password=... -v app_password=... -f db/roles.sql
create role underpin_owner login nosuperuser nocreatedb nocreaterole nobypassrls password :'owner_password';
create role underpin_app login nosuperuser nocreatedb nocreaterole nobypassrls password :'app_password';
create database underpin owner underpin_owner;
create database underpin_queue owner underpin_owner;
revoke all on database underpin, underpin_queue from public;
grant connect on database underpin, underpin_queue to underpin_app;

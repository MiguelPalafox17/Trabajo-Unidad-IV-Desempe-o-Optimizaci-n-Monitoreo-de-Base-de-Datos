-- Sesion A
SELECT pg_backend_pid();
SELECT id, importe, estado FROM ventas WHERE id = 1;
BEGIN;
UPDATE ventas SET importe = importe + 100 WHERE id = 1;

-- Sesion B
SELECT pg_backend_pid();
BEGIN;
UPDATE ventas SET importe = importe + 50 WHERE id = 1;


-- Sesion A
-- sesiones esperando por Lock
SELECT pid, wait_event_type, wait_event, state, query
FROM pg_stat_activity
WHERE wait_event_type = 'Lock';

-- quién bloquea a quién
SELECT pid, usename, state, wait_event_type, wait_event,
       pg_blocking_pids(pid) AS bloqueado_por, query
FROM pg_stat_activity
WHERE datname = current_database()
ORDER BY pid;
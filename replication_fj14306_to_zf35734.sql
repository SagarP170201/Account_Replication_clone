-- ============================================================================
-- QUICKSTART: REPLICATE UAT → PROD (ONE-TIME DATA COPY)
-- ============================================================================
--
-- Source (UAT): FJ14306
-- Target (Prod): ZF35734
-- Support Case: 01353005
--
-- WHAT HAPPENS:
--   1. Copy all data from UAT to Prod
--   2. Prod users validate data (read-only) for 2-3 days
--   3. Break replication → Prod becomes read/write
--   4. Resume tasks on Prod, suspend on UAT
--
-- WHAT GETS COPIED:
--   ✓ All databases (includes tasks, streams, pipes, procedures, stages)
--   ✓ Roles and grants
--   ✓ Integrations (API, Storage, Notification)
--
-- WHAT DOES NOT GET COPIED:
--   ✗ Users (Prod keeps its own users)
--   ✗ SSO / Active Directory config
--   ✗ Warehouses
--   ✗ Network Policies
--
-- DURING THE 2-3 DAY VALIDATION:
--   - UAT: tasks running, read/write (source of truth)
--   - Prod: read/query OK, no writes, tasks suspended (no double cost)
--
-- ============================================================================


-- ═══════════════════════════════════════════
-- PART A: SETUP (Day 0 — after Support enables the flag)
-- ═══════════════════════════════════════════


-- ── A1. RUN ON SOURCE (FJ14306) ──

USE ROLE ACCOUNTADMIN;

-- Confirm replication is enabled
SHOW REPLICATION ACCOUNTS;

-- Create the replication group
CREATE FAILOVER GROUP MIGRATION_FG
    OBJECT_TYPES = DATABASES, ROLES, INTEGRATIONS
    ALLOWED_INTEGRATION_TYPES = API INTEGRATIONS, STORAGE INTEGRATIONS, NOTIFICATION INTEGRATIONS
    ALLOWED_ACCOUNTS = ZF35734
    REPLICATION_SCHEDULE = '60 MINUTE';


-- ── A2. RUN ON TARGET (ZF35734) ──

USE ROLE ACCOUNTADMIN;

-- Link to the source replication group
CREATE FAILOVER GROUP MIGRATION_FG
    AS REPLICA OF FJ14306.MIGRATION_FG;

-- Start the first sync (this copies everything)
ALTER FAILOVER GROUP MIGRATION_FG REFRESH;

-- Check progress (run until complete)
SELECT phase_name, progress, details
FROM TABLE(INFORMATION_SCHEMA.REPLICATION_GROUP_REFRESH_PROGRESS('MIGRATION_FG'));


-- ═══════════════════════════════════════════
-- PART B: VALIDATE (Day 1-2, on TARGET: ZF35734)
-- ═══════════════════════════════════════════
-- Prod is read-only during this window. Users can query freely.

SHOW DATABASES;
SHOW ROLES;
SHOW INTEGRATIONS;

-- Spot-check row counts
-- SELECT COUNT(*) FROM <DB>.<SCHEMA>.<TABLE>;

-- Grant replicated roles to existing Prod users so they can query
-- GRANT ROLE <replicated_role> TO USER <existing_prod_user>;


-- ═══════════════════════════════════════════
-- PART C: CUTOVER (Day 2-3)
-- ═══════════════════════════════════════════


-- ── C1. FINAL SYNC (on TARGET: ZF35734) ──

ALTER FAILOVER GROUP MIGRATION_FG REFRESH;

-- Wait for completion
SELECT phase_name, progress, details
FROM TABLE(INFORMATION_SCHEMA.REPLICATION_GROUP_REFRESH_PROGRESS('MIGRATION_FG'));


-- ── C2. BREAK REPLICATION ──

-- On TARGET (ZF35734):
DROP FAILOVER GROUP MIGRATION_FG;

-- On SOURCE (FJ14306):
DROP FAILOVER GROUP MIGRATION_FG;

-- Prod databases are now READ/WRITE.


-- ── C3. RESUME TASKS ON PROD (on TARGET: ZF35734) ──

-- SHOW TASKS IN ACCOUNT;
-- ALTER TASK <db>.<schema>.<task_name> RESUME;


-- ── C4. STOP TASKS ON UAT (on SOURCE: FJ14306) ──

-- ALTER TASK <db>.<schema>.<task_name> SUSPEND;


-- ═══════════════════════════════════════════
-- DONE.
-- Prod is live (read/write, tasks running).
-- UAT is a frozen snapshot (no tasks, no writes).
-- Decommission UAT when ready.
-- ═══════════════════════════════════════════

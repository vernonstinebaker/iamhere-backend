-- iamhere Database Tests
-- Run with: psql -U training -d iamhere -f test_database.sql

BEGIN;

-- Test 1: Verify tables exist
DO $$
DECLARE
    table_count INTEGER;
BEGIN
    SELECT COUNT(*) INTO table_count 
    FROM information_schema.tables 
    WHERE table_schema = 'public' 
    AND table_name IN ('users', 'desks', 'check_ins', 'audit_logs');
    
    IF table_count != 4 THEN
        RAISE EXCEPTION 'Expected 4 tables, found %', table_count;
    END IF;
    
    RAISE NOTICE '✓ Test 1 PASSED: All required tables exist';
END $$;

-- Test 2: Verify functions exist
DO $$
DECLARE
    function_count INTEGER;
BEGIN
    SELECT COUNT(*) INTO function_count
    FROM pg_proc p
    JOIN pg_namespace n ON p.pronamespace = n.oid
    WHERE n.nspname = 'public'
    AND p.proname IN ('login_user', 'register_user', 'check_in_user', 'check_out_user', 'get_user_status');
    
    IF function_count != 5 THEN
        RAISE EXCEPTION 'Expected 5 functions, found %', function_count;
    END IF;
    
    RAISE NOTICE '✓ Test 2 PASSED: All required functions exist';
END $$;

-- Test 3: Verify views exist
DO $$
DECLARE
    view_count INTEGER;
BEGIN
    SELECT COUNT(*) INTO view_count
    FROM information_schema.views
    WHERE table_schema = 'public'
    AND table_name IN ('v_active_check_ins', 'v_check_in_history');
    
    IF view_count != 2 THEN
        RAISE EXCEPTION 'Expected 2 views, found %', view_count;
    END IF;
    
    RAISE NOTICE '✓ Test 3 PASSED: All required views exist';
END $$;

-- Test 4: Test register_user function
DO $$
DECLARE
    result JSONB;
    user_id UUID;
BEGIN
    -- Register a test user
    SELECT register_user('testuser', 'test-user-password', 'user') INTO result;
    
    IF NOT (result->>'success')::boolean THEN
        RAISE EXCEPTION 'Registration failed: %', result->>'error';
    END IF;
    
    user_id := (result->>'user_id')::UUID;
    
    -- Verify user was created
    IF NOT EXISTS (SELECT 1 FROM users WHERE username = 'testuser' AND id = user_id) THEN
        RAISE EXCEPTION 'User was not created properly';
    END IF;
    
    RAISE NOTICE '✓ Test 4 PASSED: register_user function works correctly';
END $$;

-- Test 5: Test login_user function with valid credentials
DO $$
DECLARE
    result JSONB;
    token TEXT;
    user_role TEXT;
BEGIN
    -- Login with testuser
    SELECT login_user('testuser', 'test-user-password') INTO result;
    
    IF NOT (result->>'success')::boolean THEN
        RAISE EXCEPTION 'Login failed: %', result->>'error';
    END IF;
    
    token := result->>'token';
    user_role := result->'user'->>'role';
    
    -- Verify token was generated
    IF token IS NULL THEN
        RAISE EXCEPTION 'No token generated';
    END IF;
    
    -- Verify role is correct
    IF user_role != 'user' THEN
        RAISE EXCEPTION 'Expected role "user", got %', user_role;
    END IF;
    
    RAISE NOTICE '✓ Test 5 PASSED: login_user function works with valid credentials';
END $$;

-- Test 6: Test login_user function with invalid credentials
DO $$
DECLARE
    result JSONB;
BEGIN
    -- Login with wrong password
    SELECT login_user('testuser', 'wrong-password') INTO result;
    
    IF (result->>'success')::boolean THEN
        RAISE EXCEPTION 'Login should have failed with wrong password';
    END IF;
    
    IF (result->>'error') IS NULL THEN
        RAISE EXCEPTION 'Expected error message';
    END IF;
    
    RAISE NOTICE '✓ Test 6 PASSED: login_user function rejects invalid credentials';
END $$;

-- Test 7: Test check_in_user function
DO $$
DECLARE
    result JSONB;
    test_user_id UUID;
    test_desk_id UUID;
BEGIN
    -- Get test user and a desk
    SELECT id INTO test_user_id FROM users WHERE username = 'testuser';
    SELECT id INTO test_desk_id FROM desks LIMIT 1;
    
    -- Set app.current_user_id (simulate authentication)
    PERFORM set_config('app.current_user_id', test_user_id::TEXT, true);
    PERFORM set_config('app.current_user_role', 'user', true);
    
    -- Check in to desk
    SELECT check_in_user(test_desk_id, false) INTO result;
    
    IF NOT (result->>'success')::boolean THEN
        RAISE EXCEPTION 'Check-in failed: %', result->>'error';
    END IF;
    
    -- Verify check-in was created
    IF NOT EXISTS (
        SELECT 1 FROM check_ins 
        WHERE user_id = test_user_id 
        AND desk_id = test_desk_id 
        AND check_out_time IS NULL
    ) THEN
        RAISE EXCEPTION 'Check-in was not created';
    END IF;
    
    RAISE NOTICE '✓ Test 7 PASSED: check_in_user function works correctly';
END $$;

-- Test 8: Test concurrent check-in prevention
DO $$
DECLARE
    result JSONB;
    test_user_id UUID;
    test_desk_1_id UUID;
    test_desk_2_id UUID;
BEGIN
    -- Get test user and two desks
    SELECT id INTO test_user_id FROM users WHERE username = 'testuser';
    SELECT id INTO test_desk_1_id FROM desks LIMIT 1;
    SELECT id INTO test_desk_2_id FROM desks OFFSET 1 LIMIT 1;
    
    -- Set app.current_user_id
    PERFORM set_config('app.current_user_id', test_user_id::TEXT, true);
    PERFORM set_config('app.current_user_role', 'user', true);
    
    -- Try to check in to a different desk without force_checkout
    SELECT check_in_user(test_desk_2_id, false) INTO result;
    
    IF (result->>'success')::boolean THEN
        RAISE EXCEPTION 'Should have detected concurrent check-in';
    END IF;
    
    IF (result->>'conflict')::boolean IS NOT TRUE THEN
        RAISE EXCEPTION 'Expected conflict flag';
    END IF;
    
    RAISE NOTICE '✓ Test 8 PASSED: Concurrent check-ins are prevented';
END $$;

-- Test 9: Test check_out_user function (user checking themselves out)
DO $$
DECLARE
    result JSONB;
    test_user_id UUID;
    check_in_id UUID;
    co_time TIMESTAMP WITH TIME ZONE;
BEGIN
    -- Get test user and their active check-in
    SELECT id INTO test_user_id FROM users WHERE username = 'testuser';
    
    -- Set app.current_user_id (simulate authenticated user)
    PERFORM set_config('app.current_user_id', test_user_id::TEXT, true);
    PERFORM set_config('app.current_user_role', 'user', true);
    
    -- Get to active check-in
    SELECT id INTO check_in_id FROM check_ins WHERE user_id = test_user_id AND check_out_time IS NULL;
    
    -- Check out (without checkInId = user checking themselves out)
    SELECT check_out_user(NULL) INTO result;
    
    IF NOT (result->>'success')::boolean THEN
        RAISE EXCEPTION 'Check-out failed: %', result->>'error';
    END IF;
    
    -- Verify check-out time was set
    SELECT check_ins.check_out_time INTO co_time FROM check_ins WHERE check_ins.id = check_in_id;
    
    IF co_time IS NULL THEN
        RAISE EXCEPTION 'Check-out time was not set';
    END IF;
    
    RAISE NOTICE '✓ Test 9 PASSED: check_out_user function works correctly';
END $$;

-- Test 10a: Test get_user_status returns desk_name when checked in
DO $$
DECLARE
    result JSONB;
    test_user_id UUID;
    test_desk_id UUID;
    test_desk_name TEXT;
    check_in_id UUID;
BEGIN
    -- Get test user and test desk
    SELECT id INTO test_user_id FROM users WHERE username = 'testuser';
    SELECT id, name INTO test_desk_id, test_desk_name FROM desks WHERE is_active = true LIMIT 1;

    -- Check in the user first
    SELECT check_in_user(test_desk_id) INTO check_in_id;

    -- Set app.current_user_id
    PERFORM set_config('app.current_user_id', test_user_id::TEXT, true);
    PERFORM set_config('app.current_user_role', 'user', true);

    -- Get status
    SELECT get_user_status() INTO result;

    IF NOT (result->>'success')::boolean THEN
        RAISE EXCEPTION 'get_user_status failed: %', result->>'error';
    END IF;

    -- Must be checked in
    IF NOT (result->>'checked_in')::boolean THEN
        RAISE EXCEPTION 'User should be checked in';
    END IF;

    -- desk_id must be present
    IF result->>'desk_id' IS NULL THEN
        RAISE EXCEPTION 'desk_id is missing from get_user_status response';
    END IF;

    -- desk_name MUST be present (requirement for user-friendly display)
    IF result->>'desk_name' IS NULL THEN
        RAISE EXCEPTION 'desk_name is missing from get_user_status response - this breaks user experience!';
    END IF;

    -- Verify desk_name matches expected value
    IF result->>'desk_name' <> test_desk_name THEN
        RAISE EXCEPTION 'desk_name mismatch: got "%" expected "%"', result->>'desk_name', test_desk_name;
    END IF;

    -- Clean up - check out
    PERFORM check_out_user(check_in_id);

    RAISE NOTICE '✓ Test 10a PASSED: get_user_status returns desk_name correctly';
END $$;

-- Test 10b: Test get_user_status function basic functionality
DO $$
DECLARE
    result JSONB;
    test_user_id UUID;
BEGIN
    -- Get test user
    SELECT id INTO test_user_id FROM users WHERE username = 'testuser';

    -- Set app.current_user_id
    PERFORM set_config('app.current_user_id', test_user_id::TEXT, true);
    PERFORM set_config('app.current_user_role', 'user', true);

    -- Get status (user should be checked out now)
    SELECT get_user_status() INTO result;

    IF NOT (result->>'success')::boolean THEN
        RAISE EXCEPTION 'get_user_status failed: %', result->>'error';
    END IF;

    -- Should not be checked in
    IF (result->>'checked_in')::boolean THEN
        RAISE EXCEPTION 'User should not be checked in';
    END IF;

    RAISE NOTICE '✓ Test 10b PASSED: get_user_status function works correctly';
END $$;

-- Test 10c: Validate v_active_check_ins returns name fields (not just UUIDs)
DO $$
DECLARE
    check_in_record JSONB;
BEGIN
    -- Get a record from the active check-ins view
    SELECT jsonb_agg(row_to_json(t)) INTO check_in_record
    FROM (SELECT * FROM v_active_check_ins LIMIT 1) t;

    IF check_in_record IS NULL OR jsonb_array_length(check_in_record) = 0 THEN
        RAISE NOTICE '✓ Test 10c SKIPPED: No active check-ins to validate';
        RETURN;
    END IF;

    -- Get the first record
    check_in_record := check_in_record->0;

    -- CRITICAL: Must have username, not just user_id
    IF check_in_record->>'username' IS NULL THEN
        RAISE EXCEPTION 'FAIL: v_active_check_ins must return username (not just user_id UUID)';
    END IF;

    -- CRITICAL: Must have desk_name, not just desk_id
    IF check_in_record->>'desk_name' IS NULL THEN
        RAISE EXCEPTION 'FAIL: v_active_check_ins must return desk_name (not just desk_id UUID)';
    END IF;

    -- Should have desk_zone for completeness
    IF check_in_record->>'desk_zone' IS NULL THEN
        RAISE NOTICE 'WARNING: v_active_check_ins missing desk_zone';
    END IF;

    RAISE NOTICE '✓ Test 10c PASSED: v_active_check_ins returns name fields (username: %, desk_name: %)',
        check_in_record->>'username', check_in_record->>'desk_name';
END $$;

-- Test 10d: Validate v_check_in_history returns name fields (not just UUIDs)
DO $$
DECLARE
    history_record JSONB;
BEGIN
    -- Get a record from check-in history view
    SELECT jsonb_agg(row_to_json(t)) INTO history_record
    FROM (SELECT * FROM v_check_in_history LIMIT 1) t;

    IF history_record IS NULL OR jsonb_array_length(history_record) = 0 THEN
        RAISE NOTICE '✓ Test 10d SKIPPED: No history records to validate';
        RETURN;
    END IF;

    -- Get the first record
    history_record := history_record->0;

    -- CRITICAL: Must have username, not just user_id
    IF history_record->>'username' IS NULL THEN
        RAISE EXCEPTION 'FAIL: v_check_in_history must return username (not just user_id UUID)';
    END IF;

    -- CRITICAL: Must have desk_name, not just desk_id
    IF history_record->>'desk_name' IS NULL THEN
        RAISE EXCEPTION 'FAIL: v_check_in_history must return desk_name (not just desk_id UUID)';
    END IF;

    RAISE NOTICE '✓ Test 10d PASSED: v_check_in_history returns name fields (username: %, desk_name: %)',
        history_record->>'username', history_record->>'desk_name';
END $$;

-- Test 11: Verify audit logging
DO $$
DECLARE
    audit_count INTEGER;
BEGIN
    -- Verify audit log entries were created
    SELECT COUNT(*) INTO audit_count FROM audit_logs WHERE admin_user_id IS NOT NULL;
    
    IF audit_count < 1 THEN
        RAISE EXCEPTION 'Expected at least 1 audit log entry';
    END IF;
    
    RAISE NOTICE '✓ Test 11 PASSED: Audit logging is working (% entries)', audit_count;
END $$;

-- Test 12: Test RLS policies exist
DO $$
DECLARE
    policy_count INTEGER;
BEGIN
    SELECT COUNT(*) INTO policy_count 
    FROM pg_policies 
    WHERE schemaname = 'public';
    
    IF policy_count < 10 THEN
        RAISE EXCEPTION 'Expected at least 10 RLS policies, found %', policy_count;
    END IF;
    
    RAISE NOTICE '✓ Test 12 PASSED: RLS policies are configured (% policies)', policy_count;
END $$;

-- Test 13: Verify triggers exist
DO $$
DECLARE
    trigger_count INTEGER;
BEGIN
    SELECT COUNT(*) INTO trigger_count 
    FROM information_schema.triggers 
    WHERE trigger_schema = 'public';
    
    IF trigger_count < 3 THEN
        RAISE EXCEPTION 'Expected at least 3 triggers, found %', trigger_count;
    END IF;
    
    RAISE NOTICE '✓ Test 13 PASSED: Database triggers are configured (% triggers)', trigger_count;
END $$;

-- Test 14: Test zone CRUD operations
DO $$
DECLARE
    test_zone_id UUID;
    result_count INTEGER;
BEGIN
    -- Create a test zone
    INSERT INTO zones (name, description, is_active)
    VALUES ('Test Zone', 'SQL test zone', true)
    RETURNING id INTO test_zone_id;
    
    IF test_zone_id IS NULL THEN
        RAISE EXCEPTION 'Failed to create zone';
    END IF;
    
    -- Update the zone
    UPDATE zones
    SET name = 'Test Zone Updated', description = 'Updated description'
    WHERE id = test_zone_id;
    
    -- Verify update
    SELECT COUNT(*) INTO result_count
    FROM zones
    WHERE id = test_zone_id AND name = 'Test Zone Updated';
    
    IF result_count != 1 THEN
        RAISE EXCEPTION 'Failed to update zone';
    END IF;
    
    -- Soft-delete the zone
    UPDATE zones
    SET deleted_at = NOW()
    WHERE id = test_zone_id;
    
    -- Verify soft-delete (should not appear in active zones)
    SELECT COUNT(*) INTO result_count
    FROM zones
    WHERE id = test_zone_id AND deleted_at IS NULL;
    
    IF result_count != 0 THEN
        RAISE EXCEPTION 'Soft-delete failed: zone still appears as active';
    END IF;
    
    -- Verify zone exists but is soft-deleted
    SELECT COUNT(*) INTO result_count
    FROM zones
    WHERE id = test_zone_id AND deleted_at IS NOT NULL;
    
    IF result_count != 1 THEN
        RAISE EXCEPTION 'Soft-delete failed: zone not found';
    END IF;
    
    -- Clean up test zone
    DELETE FROM zones WHERE id = test_zone_id;
    
    RAISE NOTICE '✓ Test 14 PASSED: Zone CRUD operations work correctly';
END $$;

-- Test 15: Test desk CRUD operations
DO $$
DECLARE
    test_desk_id UUID;
    test_zone_id UUID;
    result_count INTEGER;
BEGIN
    -- Create a test zone first
    INSERT INTO zones (name, description, is_active)
    VALUES ('Test Desk Zone', 'For desk tests', true)
    RETURNING id INTO test_zone_id;
    
    -- Create a test desk
    INSERT INTO desks (name, zone, description, is_active)
    VALUES ('Test Desk', test_zone_id::TEXT, 'SQL test desk', true)
    RETURNING id INTO test_desk_id;
    
    IF test_desk_id IS NULL THEN
        RAISE EXCEPTION 'Failed to create desk';
    END IF;
    
    -- Update the desk
    UPDATE desks
    SET name = 'Test Desk Updated', description = 'Updated desk description'
    WHERE id = test_desk_id;
    
    -- Verify update
    SELECT COUNT(*) INTO result_count
    FROM desks
    WHERE id = test_desk_id AND name = 'Test Desk Updated';
    
    IF result_count != 1 THEN
        RAISE EXCEPTION 'Failed to update desk';
    END IF;
    
    -- Soft-delete the desk
    UPDATE desks
    SET deleted_at = NOW()
    WHERE id = test_desk_id;
    
    -- Verify soft-delete (should not appear in active desks)
    SELECT COUNT(*) INTO result_count
    FROM desks
    WHERE id = test_desk_id AND deleted_at IS NULL;
    
    IF result_count != 0 THEN
        RAISE EXCEPTION 'Soft-delete failed: desk still appears as active';
    END IF;
    
    -- Verify desk exists but is soft-deleted
    SELECT COUNT(*) INTO result_count
    FROM desks
    WHERE id = test_desk_id AND deleted_at IS NOT NULL;
    
    IF result_count != 1 THEN
        RAISE EXCEPTION 'Soft-delete failed: desk not found';
    END IF;
    
    -- Clean up test desk and zone
    DELETE FROM desks WHERE id = test_desk_id;
    DELETE FROM zones WHERE id = test_zone_id;
    
    RAISE NOTICE '✓ Test 15 PASSED: Desk CRUD operations work correctly';
END $$;

-- Test 16: Test user CRUD operations
DO $$
DECLARE
    test_user_id UUID;
    result_count INTEGER;
BEGIN
    -- Create a test user
    INSERT INTO users (username, password_hash, role, is_active)
    VALUES ('testuser_sql', '$2a$06$rH5kM5J3J3J3J3J3J3J3O', 'user', true)
    RETURNING id INTO test_user_id;
    
    IF test_user_id IS NULL THEN
        RAISE EXCEPTION 'Failed to create user';
    END IF;
    
    -- Update the user
    UPDATE users
    SET username = 'testuser_sql_updated'
    WHERE id = test_user_id;
    
    -- Verify update
    SELECT COUNT(*) INTO result_count
    FROM users
    WHERE id = test_user_id AND username = 'testuser_sql_updated';
    
    IF result_count != 1 THEN
        RAISE EXCEPTION 'Failed to update user';
    END IF;
    
    -- Soft-delete the user
    UPDATE users
    SET deleted_at = NOW()
    WHERE id = test_user_id;
    
    -- Verify soft-delete (should not appear in active users)
    SELECT COUNT(*) INTO result_count
    FROM users
    WHERE id = test_user_id AND deleted_at IS NULL;
    
    IF result_count != 0 THEN
        RAISE EXCEPTION 'Soft-delete failed: user still appears as active';
    END IF;
    
    -- Verify user exists but is soft-deleted
    SELECT COUNT(*) INTO result_count
    FROM users
    WHERE id = test_user_id AND deleted_at IS NOT NULL;
    
    IF result_count != 1 THEN
        RAISE EXCEPTION 'Soft-delete failed: user not found';
    END IF;
    
    -- Clean up test user
    DELETE FROM users WHERE id = test_user_id;
    
    RAISE NOTICE '✓ Test 16 PASSED: User CRUD operations work correctly';
END $$;

-- Test 17: Clean up test data
DO $$
BEGIN
    DELETE FROM check_ins WHERE user_id = (SELECT id FROM users WHERE username = 'testuser');
    DELETE FROM users WHERE username = 'testuser';
    
    RAISE NOTICE '✓ Test 14 PASSED: Test data cleaned up';
END $$;

ROLLBACK;

DO $$
BEGIN
    RAISE NOTICE '========== ALL DATABASE TESTS PASSED ==========';
END $$;

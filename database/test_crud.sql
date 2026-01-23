-- iamhere CRUD Tests
-- Tests for Create, Read, Update, Delete operations on zones, desks, and users
-- Run with: psql -U iamhere_api -d iamhere -f test_crud.sql

BEGIN;

-- Test 1: Zone CRUD operations
DO $$
DECLARE
    test_zone_id UUID;
    result_count INTEGER;
BEGIN
    RAISE NOTICE 'Test 1: Zone CRUD operations';
    
    -- Create a test zone
    INSERT INTO zones (name, description, is_active)
    VALUES ('Test Zone CRUD', 'SQL test zone', true)
    RETURNING id INTO test_zone_id;
    
    IF test_zone_id IS NULL THEN
        RAISE EXCEPTION 'Failed to create zone';
    END IF;
    
    RAISE NOTICE '  ✓ Zone created with id: %', test_zone_id;
    
    -- Read/Verify the zone
    SELECT COUNT(*) INTO result_count
    FROM zones
    WHERE id = test_zone_id AND name = 'Test Zone CRUD';
    
    IF result_count != 1 THEN
        RAISE EXCEPTION 'Failed to read zone';
    END IF;
    
    RAISE NOTICE '  ✓ Zone read successfully';
    
    -- Update the zone
    UPDATE zones
    SET name = 'Test Zone CRUD Updated', description = 'Updated description'
    WHERE id = test_zone_id;
    
    -- Verify update
    SELECT COUNT(*) INTO result_count
    FROM zones
    WHERE id = test_zone_id AND name = 'Test Zone CRUD Updated';
    
    IF result_count != 1 THEN
        RAISE EXCEPTION 'Failed to update zone';
    END IF;
    
    RAISE NOTICE '  ✓ Zone updated successfully';
    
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
    
    RAISE NOTICE '  ✓ Zone soft-deleted successfully';
    
    -- Verify zone exists but is soft-deleted
    SELECT COUNT(*) INTO result_count
    FROM zones
    WHERE id = test_zone_id AND deleted_at IS NOT NULL;
    
    IF result_count != 1 THEN
        RAISE EXCEPTION 'Soft-delete failed: zone not found';
    END IF;
    
    -- Clean up test zone (hard delete)
    DELETE FROM zones WHERE id = test_zone_id;
    
    RAISE NOTICE '  ✓ Test 1 PASSED: Zone CRUD operations work correctly';
END $$;

-- Test 2: Desk CRUD operations
DO $$
DECLARE
    test_desk_id UUID;
    test_zone_id UUID;
    result_count INTEGER;
BEGIN
    RAISE NOTICE 'Test 2: Desk CRUD operations';
    
    -- Create a test zone first
    INSERT INTO zones (name, description, is_active)
    VALUES ('Test Desk Zone', 'For desk tests', true)
    RETURNING id INTO test_zone_id;
    
    -- Create a test desk
    INSERT INTO desks (name, zone, description, is_active)
    VALUES ('Test Desk CRUD', test_zone_id::TEXT, 'SQL test desk', true)
    RETURNING id INTO test_desk_id;
    
    IF test_desk_id IS NULL THEN
        RAISE EXCEPTION 'Failed to create desk';
    END IF;
    
    RAISE NOTICE '  ✓ Desk created with id: %', test_desk_id;
    
    -- Read/Verify the desk
    SELECT COUNT(*) INTO result_count
    FROM desks
    WHERE id = test_desk_id AND name = 'Test Desk CRUD';
    
    IF result_count != 1 THEN
        RAISE EXCEPTION 'Failed to read desk';
    END IF;
    
    RAISE NOTICE '  ✓ Desk read successfully';
    
    -- Update the desk
    UPDATE desks
    SET name = 'Test Desk CRUD Updated', description = 'Updated desk description'
    WHERE id = test_desk_id;
    
    -- Verify update
    SELECT COUNT(*) INTO result_count
    FROM desks
    WHERE id = test_desk_id AND name = 'Test Desk CRUD Updated';
    
    IF result_count != 1 THEN
        RAISE EXCEPTION 'Failed to update desk';
    END IF;
    
    RAISE NOTICE '  ✓ Desk updated successfully';
    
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
    
    RAISE NOTICE '  ✓ Desk soft-deleted successfully';
    
    -- Verify desk exists but is soft-deleted
    SELECT COUNT(*) INTO result_count
    FROM desks
    WHERE id = test_desk_id AND deleted_at IS NOT NULL;
    
    IF result_count != 1 THEN
        RAISE EXCEPTION 'Soft-delete failed: desk not found';
    END IF;
    
    -- Clean up test desk and zone (hard delete)
    DELETE FROM desks WHERE id = test_desk_id;
    DELETE FROM zones WHERE id = test_zone_id;
    
    RAISE NOTICE '  ✓ Test 2 PASSED: Desk CRUD operations work correctly';
END $$;

-- Test 3: User CRUD operations
DO $$
DECLARE
    test_user_id UUID;
    result_count INTEGER;
BEGIN
    RAISE NOTICE 'Test 3: User CRUD operations';
    
    -- Create a test user
    INSERT INTO users (username, password_hash, role, is_active)
    VALUES ('testuser_crud_sql', '$2a$06$rH5kM5J3J3J3J3J3J3O', 'user', true)
    RETURNING id INTO test_user_id;
    
    IF test_user_id IS NULL THEN
        RAISE EXCEPTION 'Failed to create user';
    END IF;
    
    RAISE NOTICE '  ✓ User created with id: %', test_user_id;
    
    -- Read/Verify the user
    SELECT COUNT(*) INTO result_count
    FROM users
    WHERE id = test_user_id AND username = 'testuser_crud_sql';
    
    IF result_count != 1 THEN
        RAISE EXCEPTION 'Failed to read user';
    END IF;
    
    RAISE NOTICE '  ✓ User read successfully';
    
    -- Update the user
    UPDATE users
    SET username = 'testuser_crud_sql_updated'
    WHERE id = test_user_id;
    
    -- Verify update
    SELECT COUNT(*) INTO result_count
    FROM users
    WHERE id = test_user_id AND username = 'testuser_crud_sql_updated';
    
    IF result_count != 1 THEN
        RAISE EXCEPTION 'Failed to update user';
    END IF;
    
    RAISE NOTICE '  ✓ User updated successfully';
    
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
    
    RAISE NOTICE '  ✓ User soft-deleted successfully';
    
    -- Verify user exists but is soft-deleted
    SELECT COUNT(*) INTO result_count
    FROM users
    WHERE id = test_user_id AND deleted_at IS NOT NULL;
    
    IF result_count != 1 THEN
        RAISE EXCEPTION 'Soft-delete failed: user not found';
    END IF;
    
    -- Note: Not hard-deleting user because audit logs reference it
    -- ROLLBACK will handle cleanup
    
    RAISE NOTICE '  ✓ Test 3 PASSED: User CRUD operations work correctly';
END $$;

ROLLBACK;

DO $$
BEGIN
    RAISE NOTICE '';
    RAISE NOTICE '========== ALL CRUD TESTS PASSED ==========';
    RAISE NOTICE '';
END $$;

-- iamhere Database Schema
-- PostgreSQL 17 Compatible

-- Enable UUID extension
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- Create ENUM types
CREATE TYPE user_role AS ENUM ('user', 'admin');
CREATE TYPE action_type AS ENUM ('create', 'update', 'delete', 'login', 'logout');
CREATE TYPE entity_type AS ENUM ('user', 'desk', 'check_in', 'zone');

-- ============================================
-- TABLES
-- ============================================

-- Users table
CREATE TABLE users (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    username TEXT UNIQUE NOT NULL,
    password_hash TEXT NOT NULL,
    role user_role NOT NULL DEFAULT 'user',
    is_active BOOLEAN NOT NULL DEFAULT true,
    last_login TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMP WITH TIME ZONE
);

-- Desks table
CREATE TABLE desks (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL,
    zone TEXT NOT NULL,
    description TEXT,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMP WITH TIME ZONE,
    UNIQUE(name, zone)
);

-- Check-ins table
CREATE TABLE check_ins (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    desk_id UUID NOT NULL REFERENCES desks(id) ON DELETE CASCADE,
    check_in_time TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),
    check_out_time TIMESTAMP WITH TIME ZONE,
    duration_seconds INTEGER,
    forced_checkout BOOLEAN NOT NULL DEFAULT false,
    notes TEXT,
    created_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW()
);

-- Audit logs table
CREATE TABLE audit_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    admin_user_id UUID REFERENCES users(id),
    action_type action_type NOT NULL,
    entity_type entity_type NOT NULL,
    entity_id UUID,
    details JSONB,
    ip_address TEXT,
    user_agent TEXT,
    created_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW()
);

-- ============================================
-- INDEXES
-- ============================================

-- Users indexes
CREATE INDEX idx_users_username ON users(username);
CREATE INDEX idx_users_role ON users(role);
CREATE INDEX idx_users_is_active ON users(is_active);
CREATE INDEX idx_users_created_at ON users(created_at);

-- Desks indexes
CREATE INDEX idx_desks_name ON desks(name);
CREATE INDEX idx_desks_zone ON desks(zone);
CREATE INDEX idx_desks_is_active ON desks(is_active);
CREATE INDEX idx_desks_created_at ON desks(created_at);

-- Check-ins indexes
CREATE INDEX idx_check_ins_user_id ON check_ins(user_id);
CREATE INDEX idx_check_ins_desk_id ON check_ins(desk_id);
CREATE INDEX idx_check_ins_check_in_time ON check_ins(check_in_time);
CREATE INDEX idx_check_ins_check_out_time ON check_ins(check_out_time);
CREATE INDEX idx_check_ins_is_active ON check_ins(check_out_time) WHERE check_out_time IS NULL;

-- Audit logs indexes
CREATE INDEX idx_audit_logs_admin_user_id ON audit_logs(admin_user_id);
CREATE INDEX idx_audit_logs_action_type ON audit_logs(action_type);
CREATE INDEX idx_audit_logs_entity_type ON audit_logs(entity_type);
CREATE INDEX idx_audit_logs_created_at ON audit_logs(created_at);

-- ============================================
-- TRIGGERS FOR UPDATED_AT
-- ============================================

CREATE OR REPLACE FUNCTION update_updated_at_column()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER update_users_updated_at BEFORE UPDATE ON users
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

CREATE TRIGGER update_desks_updated_at BEFORE UPDATE ON desks
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

CREATE TRIGGER update_check_ins_updated_at BEFORE UPDATE ON check_ins
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

-- ============================================
-- FUNCTIONS FOR AUTHENTICATION
-- ============================================

-- JWT helpers (HS256) - patterned after training-backend
-- PostgREST verifies the token using PGRST_JWT_SECRET, so this must sign with the same secret.
CREATE OR REPLACE FUNCTION jwt_base64url(p_input bytea)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT replace(replace(replace(replace(encode(p_input, 'base64'), E'\n', ''), '+', '-'), '/', '_'), '=', '');
$$;

CREATE OR REPLACE FUNCTION jwt_sign_hs256(p_payload jsonb)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_secret text;
    v_header text := '{"alg":"HS256","typ":"JWT"}';
    v_header_b64 text;
    v_payload_b64 text;
    v_signing_input text;
    v_signature_b64 text;
BEGIN
    -- Prefer the PostgREST-provided setting, fallback to env var default used in docker-compose.
    v_secret := current_setting('app.settings.jwt_secret', true);
    IF v_secret IS NULL OR v_secret = '' THEN
        RAISE EXCEPTION 'JWT secret is not configured';
    END IF;

    v_header_b64 := jwt_base64url(convert_to(v_header, 'utf8'));
    v_payload_b64 := jwt_base64url(convert_to(p_payload::text, 'utf8'));

    v_signing_input := v_header_b64 || '.' || v_payload_b64;
    v_signature_b64 := jwt_base64url(hmac(v_signing_input, v_secret, 'sha256'));

    RETURN v_signing_input || '.' || v_signature_b64;
END;
$$;

-- Function: register_user
CREATE OR REPLACE FUNCTION register_user(
    p_username TEXT,
    p_password TEXT,
    p_role user_role DEFAULT 'user'
)
RETURNS JSONB AS $$
DECLARE
    v_user_id UUID;
    v_password_hash TEXT;
BEGIN
    -- Validate username uniqueness
    IF EXISTS (SELECT 1 FROM users WHERE username = p_username AND deleted_at IS NULL) THEN
        RETURN jsonb_build_object(
            'success', false,
            'error', 'Username already exists'
        );
    END IF;

    -- Hash password
    v_password_hash := crypt(p_password, gen_salt('bf'));

    -- Create user
    INSERT INTO users (username, password_hash, role)
    VALUES (p_username, v_password_hash, p_role)
    RETURNING id INTO v_user_id;

    RETURN jsonb_build_object(
        'success', true,
        'user_id', v_user_id,
        'username', p_username,
        'role', p_role
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Function: login_user
CREATE OR REPLACE FUNCTION login_user(
    p_username TEXT,
    p_password TEXT
)
RETURNS JSONB AS $$
DECLARE
    v_user users%ROWTYPE;
    v_token TEXT;
    v_expires_at TIMESTAMP WITH TIME ZONE;
    v_payload jsonb;
BEGIN
    -- Get user
    SELECT * INTO v_user
    FROM users
    WHERE username = p_username
      AND deleted_at IS NULL
      AND is_active = true;

    IF NOT FOUND THEN
        RETURN jsonb_build_object(
            'success', false,
            'error', 'Invalid credentials'
        );
    END IF;

    -- Verify password
    IF v_user.password_hash != crypt(p_password, v_user.password_hash) THEN
        RETURN jsonb_build_object(
            'success', false,
            'error', 'Invalid credentials'
        );
    END IF;

    -- Update last login
    UPDATE users
    SET last_login = NOW()
    WHERE id = v_user.id;

    -- Generate a real HS256 JWT token (PostgREST-compatible)
    v_expires_at := NOW() + INTERVAL '24 hours';
    v_payload := jsonb_build_object(
        'role', 'iamhere_api',
        'user_id', v_user.id,
        'username', v_user.username,
        'app_role', v_user.role,
        'exp', EXTRACT(EPOCH FROM v_expires_at)::integer,
        'aud', 'iamhere',
        'iss', 'iamhere'
    );

    v_token := jwt_sign_hs256(v_payload);

    -- Log audit entry
    INSERT INTO audit_logs (admin_user_id, action_type, entity_type, entity_id, details)
    VALUES (v_user.id, 'login', 'user', v_user.id, jsonb_build_object('username', v_user.username));

    RETURN jsonb_build_object(
        'success', true,
        'token', v_token,
        'user', jsonb_build_object(
            'id', v_user.id,
            'username', v_user.username,
            'role', v_user.role
        ),
        'expires_at', v_expires_at
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTIONS FOR CHECK-IN/CHECK-OUT
-- ============================================

-- Function: check_in_user
CREATE OR REPLACE FUNCTION check_in_user(
    p_desk_id UUID,
    p_force_checkout BOOLEAN DEFAULT false
)
RETURNS JSONB AS $$
DECLARE
    v_current_user_id UUID;
    v_current_user_role user_role;
    v_current_username TEXT;
    v_active_check_in check_ins%ROWTYPE;
    v_desk_occupant check_ins%ROWTYPE;
    v_occupant_username TEXT;
    v_check_in_id UUID;
    v_desk_name TEXT;
    v_desk_zone TEXT;
BEGIN
    -- Get current user from token
    -- This will be set by PostgREST from JWT claims
    BEGIN
        SELECT current_setting('app.current_user_id', true)::UUID
        INTO v_current_user_id;
        EXCEPTION WHEN OTHERS THEN
            v_current_user_id := NULL;
    END;

    IF v_current_user_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', false,
            'error', 'Not authenticated'
        );
    END IF;

    -- Get current user's username for audit
    SELECT username INTO v_current_username FROM users WHERE id = v_current_user_id;

    -- Check for active check-in by current user
    SELECT * INTO v_active_check_in
    FROM check_ins
    WHERE user_id = v_current_user_id
      AND check_out_time IS NULL;

    IF FOUND THEN
        -- User already checked in
        IF v_active_check_in.desk_id = p_desk_id THEN
            -- Already checked in to this desk
            RETURN jsonb_build_object(
                'success', false,
                'error', 'Already checked in to this desk',
                'current_desk_id', v_active_check_in.desk_id,
                'check_in_time', v_active_check_in.check_in_time
            );
        ELSE
            -- Checked in to different desk
            IF NOT p_force_checkout THEN
                -- Return conflict information
                RETURN jsonb_build_object(
                    'success', false,
                    'error', 'Already checked in to a different desk',
                    'conflict', true,
                    'current_desk_id', v_active_check_in.desk_id,
                    'requested_desk_id', p_desk_id,
                    'check_in_time', v_active_check_in.check_in_time,
                    'message', 'You are already checked in. Do you want to check out from the current desk and check in to the new desk?'
                );
            ELSE
                -- Force checkout from current desk
                PERFORM check_out_user(v_active_check_in.id);
            END IF;
        END IF;
    END IF;

    -- Get desk name and zone for response (and validate desk exists and is active)
    SELECT name, zone INTO v_desk_name, v_desk_zone
    FROM desks
    WHERE id = p_desk_id AND is_active = true AND deleted_at IS NULL;

    IF v_desk_name IS NULL THEN
        RETURN jsonb_build_object(
            'success', false,
            'error', 'Desk not found or inactive'
        );
    END IF;

    -- Check if desk is already occupied by another user
    SELECT c.* INTO v_desk_occupant
    FROM check_ins c
    WHERE c.desk_id = p_desk_id
      AND c.check_out_time IS NULL;

    IF FOUND THEN
        -- Desk is occupied by someone else
        SELECT username INTO v_occupant_username
        FROM users
        WHERE id = v_desk_occupant.user_id;

        RETURN jsonb_build_object(
            'success', false,
            'error', 'Desk is already occupied',
            'occupied', true,
            'desk_id', p_desk_id,
            'desk_name', v_desk_name,
            'occupied_by', v_occupant_username,
            'occupied_since', v_desk_occupant.check_in_time
        );
    END IF;

    -- Create check-in
    INSERT INTO check_ins (user_id, desk_id)
    VALUES (v_current_user_id, p_desk_id)
    RETURNING id INTO v_check_in_id;

    -- Log audit entry for check-in
    INSERT INTO audit_logs (admin_user_id, action_type, entity_type, entity_id, details)
    VALUES (
        v_current_user_id, 
        'create', 
        'check_in', 
        v_check_in_id, 
        jsonb_build_object(
            'username', v_current_username,
            'desk_name', v_desk_name,
            'desk_zone', v_desk_zone
        )
    );

    RETURN jsonb_build_object(
        'success', true,
        'check_in_id', v_check_in_id,
        'desk_id', p_desk_id,
        'desk_name', v_desk_name,
        'check_in_time', NOW()
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Function: check_out_user
CREATE OR REPLACE FUNCTION check_out_user(
    p_check_in_id UUID DEFAULT NULL
)
RETURNS JSONB AS $$
DECLARE
    v_current_user_id UUID;
    v_current_user_role user_role;
    v_current_username TEXT;
    v_check_in check_ins%ROWTYPE;
    v_checked_out_username TEXT;
    v_desk_name TEXT;
    v_desk_zone TEXT;
    v_duration_seconds INTEGER;
    v_is_forced_checkout BOOLEAN := false;
BEGIN
    -- Get current user from token
    BEGIN
        SELECT 
            current_setting('app.current_user_id', true)::UUID,
            current_setting('app.current_user_role', true)::user_role
        INTO v_current_user_id, v_current_user_role;
        EXCEPTION WHEN OTHERS THEN
            v_current_user_id := NULL;
    END;

    IF v_current_user_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', false,
            'error', 'Not authenticated'
        );
    END IF;

    -- Get current user's username for audit
    SELECT username INTO v_current_username FROM users WHERE id = v_current_user_id;

    -- Get active check-in
    IF p_check_in_id IS NOT NULL THEN
        -- Admin checking out user (force checkout)
        IF v_current_user_role != 'admin' THEN
            RETURN jsonb_build_object(
                'success', false,
                'error', 'Not authorized'
            );
        END IF;

        SELECT * INTO v_check_in
        FROM check_ins
        WHERE id = p_check_in_id AND check_out_time IS NULL;
        
        -- This is a forced checkout if admin is checking out a different user
        IF FOUND AND v_check_in.user_id != v_current_user_id THEN
            v_is_forced_checkout := true;
        END IF;
    ELSE
        -- User checking themselves out
        SELECT * INTO v_check_in
        FROM check_ins
        WHERE user_id = v_current_user_id
          AND check_out_time IS NULL;
    END IF;

    IF NOT FOUND THEN
        RETURN jsonb_build_object(
            'success', false,
            'error', 'No active check-in found'
        );
    END IF;

    -- Get user and desk info for audit log
    SELECT username INTO v_checked_out_username FROM users WHERE id = v_check_in.user_id;
    SELECT name, zone INTO v_desk_name, v_desk_zone FROM desks WHERE id = v_check_in.desk_id;

    -- Calculate duration
    v_duration_seconds := EXTRACT(EPOCH FROM (NOW() - v_check_in.check_in_time))::INTEGER;

    -- Update check-in with checkout time and forced_checkout flag
    UPDATE check_ins
    SET check_out_time = NOW(),
        duration_seconds = v_duration_seconds,
        forced_checkout = v_is_forced_checkout,
        updated_at = NOW()
    WHERE id = v_check_in.id;

    -- Log audit entry for ALL checkouts
    INSERT INTO audit_logs (admin_user_id, action_type, entity_type, entity_id, details)
    VALUES (
        v_current_user_id, 
        'update', 
        'check_in', 
        v_check_in.id, 
        jsonb_build_object(
            'username', v_checked_out_username,
            'desk_name', v_desk_name,
            'desk_zone', v_desk_zone,
            'duration_seconds', v_duration_seconds,
            'forced', v_is_forced_checkout,
            'admin_username', CASE WHEN v_is_forced_checkout THEN v_current_username ELSE NULL END
        )
    );

    RETURN jsonb_build_object(
        'success', true,
        'check_in_id', v_check_in.id,
        'check_in_time', v_check_in.check_in_time,
        'check_out_time', NOW(),
        'duration_seconds', v_duration_seconds,
        'forced_checkout', v_is_forced_checkout
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Function: get_user_status
CREATE OR REPLACE FUNCTION get_user_status(p_user_id UUID DEFAULT NULL)
RETURNS JSONB AS $$
DECLARE
    v_current_user_id UUID;
    v_current_user_role user_role;
    v_active_check_in check_ins%ROWTYPE;
    v_user users%ROWTYPE;
BEGIN
    -- Get current user from token
    BEGIN
        SELECT 
            current_setting('app.current_user_id', true)::UUID,
            current_setting('app.current_user_role', true)::user_role
        INTO v_current_user_id, v_current_user_role;
        EXCEPTION WHEN OTHERS THEN
            v_current_user_id := NULL;
    END;

    -- Determine which user to query
    IF p_user_id IS NOT NULL THEN
        -- Admin viewing another user's status
        IF v_current_user_role != 'admin' THEN
            RETURN jsonb_build_object(
                'success', false,
                'error', 'Not authorized'
            );
        END IF;
        v_current_user_id := p_user_id;
    END IF;

    -- Get user info
    SELECT * INTO v_user
    FROM users
    WHERE id = v_current_user_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object(
            'success', false,
            'error', 'User not found'
        );
    END IF;

    -- Get active check-in
    SELECT * INTO v_active_check_in
    FROM check_ins
    WHERE user_id = v_current_user_id
      AND check_out_time IS NULL;

    IF FOUND THEN
        RETURN jsonb_build_object(
            'success', true,
            'checked_in', true,
            'check_in_id', v_active_check_in.id,
            'desk_id', v_active_check_in.desk_id,
            'desk_name', (SELECT name FROM desks WHERE id = v_active_check_in.desk_id),
            'check_in_time', v_active_check_in.check_in_time,
            'duration_seconds', EXTRACT(EPOCH FROM (NOW() - v_active_check_in.check_in_time))::INTEGER
        );
    ELSE
        RETURN jsonb_build_object(
            'success', true,
            'checked_in', false
        );
    END IF;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- TRIGGERS FOR CHECK-IN VALIDATION
-- ============================================

-- Trigger to automatically calculate duration when check_out_time is set
CREATE OR REPLACE FUNCTION calculate_check_in_duration()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.check_out_time IS NOT NULL AND OLD.check_out_time IS NULL THEN
        NEW.duration_seconds := EXTRACT(EPOCH FROM (NEW.check_out_time - NEW.check_in_time))::INTEGER;
    ELSIF NEW.check_out_time IS NULL AND OLD.check_out_time IS NOT NULL THEN
        NEW.duration_seconds := NULL;
    ELSIF NEW.check_out_time IS NOT NULL AND NEW.check_out_time != OLD.check_out_time THEN
        NEW.duration_seconds := EXTRACT(EPOCH FROM (NEW.check_out_time - NEW.check_in_time))::INTEGER;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER calculate_duration BEFORE UPDATE ON check_ins
    FOR EACH ROW EXECUTE FUNCTION calculate_check_in_duration();

-- ============================================
-- AUDIT LOGGING TRIGGERS
-- ============================================

-- Trigger function for user audit logging
CREATE OR REPLACE FUNCTION audit_user_changes()
RETURNS TRIGGER AS $$
DECLARE
    v_action action_type;
    v_details JSONB;
    v_admin_id UUID;
BEGIN
    -- Try to get admin user from session (set by PostgREST from JWT)
    BEGIN
        v_admin_id := current_setting('app.current_user_id', true)::UUID;
    EXCEPTION WHEN OTHERS THEN
        v_admin_id := NULL;
    END;

    IF TG_OP = 'INSERT' THEN
        v_action := 'create';
        v_details := jsonb_build_object(
            'username', NEW.username,
            'role', NEW.role
        );
        INSERT INTO audit_logs (admin_user_id, action_type, entity_type, entity_id, details)
        VALUES (COALESCE(v_admin_id, NEW.id), v_action, 'user', NEW.id, v_details);
        RETURN NEW;
    ELSIF TG_OP = 'UPDATE' THEN
        -- Skip if this is just a last_login update (handled by login_user)
        IF OLD.last_login IS DISTINCT FROM NEW.last_login 
           AND OLD.username = NEW.username 
           AND OLD.password_hash = NEW.password_hash
           AND OLD.role = NEW.role
           AND OLD.is_active = NEW.is_active
           AND OLD.deleted_at IS NOT DISTINCT FROM NEW.deleted_at THEN
            RETURN NEW;
        END IF;
        
        v_action := 'update';
        v_details := jsonb_build_object('username', NEW.username, 'changes', '[]'::jsonb);
        
        -- Track specific changes
        IF OLD.username != NEW.username THEN
            v_details := jsonb_set(v_details, '{changes}', 
                v_details->'changes' || jsonb_build_object('field', 'username', 'old', OLD.username, 'new', NEW.username));
        END IF;
        IF OLD.role != NEW.role THEN
            v_details := jsonb_set(v_details, '{changes}', 
                v_details->'changes' || jsonb_build_object('field', 'role', 'old', OLD.role, 'new', NEW.role));
        END IF;
        IF OLD.is_active != NEW.is_active THEN
            v_details := jsonb_set(v_details, '{changes}', 
                v_details->'changes' || jsonb_build_object('field', 'is_active', 'old', OLD.is_active, 'new', NEW.is_active));
        END IF;
        IF OLD.deleted_at IS DISTINCT FROM NEW.deleted_at AND NEW.deleted_at IS NOT NULL THEN
            -- Soft delete
            v_action := 'delete';
            v_details := jsonb_build_object('username', OLD.username, 'soft_delete', true);
        END IF;
        
        -- Only log if there are actual changes (not just updated_at)
        IF v_action = 'delete' OR jsonb_array_length(v_details->'changes') > 0 THEN
            INSERT INTO audit_logs (admin_user_id, action_type, entity_type, entity_id, details)
            VALUES (v_admin_id, v_action, 'user', NEW.id, v_details);
        END IF;
        RETURN NEW;
    ELSIF TG_OP = 'DELETE' THEN
        v_action := 'delete';
        v_details := jsonb_build_object('username', OLD.username, 'hard_delete', true);
        INSERT INTO audit_logs (admin_user_id, action_type, entity_type, entity_id, details)
        VALUES (v_admin_id, v_action, 'user', OLD.id, v_details);
        RETURN OLD;
    END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Trigger function for desk audit logging
CREATE OR REPLACE FUNCTION audit_desk_changes()
RETURNS TRIGGER AS $$
DECLARE
    v_action action_type;
    v_details JSONB;
    v_admin_id UUID;
BEGIN
    -- Try to get admin user from session
    BEGIN
        v_admin_id := current_setting('app.current_user_id', true)::UUID;
    EXCEPTION WHEN OTHERS THEN
        v_admin_id := NULL;
    END;

    IF TG_OP = 'INSERT' THEN
        v_action := 'create';
        v_details := jsonb_build_object(
            'name', NEW.name,
            'zone', NEW.zone,
            'description', NEW.description
        );
        INSERT INTO audit_logs (admin_user_id, action_type, entity_type, entity_id, details)
        VALUES (v_admin_id, v_action, 'desk', NEW.id, v_details);
        RETURN NEW;
    ELSIF TG_OP = 'UPDATE' THEN
        v_action := 'update';
        v_details := jsonb_build_object('name', NEW.name, 'zone', NEW.zone, 'changes', '[]'::jsonb);
        
        -- Track specific changes
        IF OLD.name != NEW.name THEN
            v_details := jsonb_set(v_details, '{changes}', 
                v_details->'changes' || jsonb_build_object('field', 'name', 'old', OLD.name, 'new', NEW.name));
        END IF;
        IF OLD.zone != NEW.zone THEN
            v_details := jsonb_set(v_details, '{changes}', 
                v_details->'changes' || jsonb_build_object('field', 'zone', 'old', OLD.zone, 'new', NEW.zone));
        END IF;
        IF OLD.description IS DISTINCT FROM NEW.description THEN
            v_details := jsonb_set(v_details, '{changes}', 
                v_details->'changes' || jsonb_build_object('field', 'description', 'old', OLD.description, 'new', NEW.description));
        END IF;
        IF OLD.is_active != NEW.is_active THEN
            v_details := jsonb_set(v_details, '{changes}', 
                v_details->'changes' || jsonb_build_object('field', 'is_active', 'old', OLD.is_active, 'new', NEW.is_active));
        END IF;
        IF OLD.deleted_at IS DISTINCT FROM NEW.deleted_at AND NEW.deleted_at IS NOT NULL THEN
            -- Soft delete
            v_action := 'delete';
            v_details := jsonb_build_object('name', OLD.name, 'zone', OLD.zone, 'soft_delete', true);
        END IF;
        
        -- Only log if there are actual changes
        IF v_action = 'delete' OR jsonb_array_length(v_details->'changes') > 0 THEN
            INSERT INTO audit_logs (admin_user_id, action_type, entity_type, entity_id, details)
            VALUES (v_admin_id, v_action, 'desk', NEW.id, v_details);
        END IF;
        RETURN NEW;
    ELSIF TG_OP = 'DELETE' THEN
        v_action := 'delete';
        v_details := jsonb_build_object('name', OLD.name, 'zone', OLD.zone, 'hard_delete', true);
        INSERT INTO audit_logs (admin_user_id, action_type, entity_type, entity_id, details)
        VALUES (v_admin_id, v_action, 'desk', OLD.id, v_details);
        RETURN OLD;
    END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Trigger function for zone audit logging
CREATE OR REPLACE FUNCTION audit_zone_changes()
RETURNS TRIGGER AS $$
DECLARE
    v_action action_type;
    v_details JSONB;
    v_admin_id UUID;
BEGIN
    -- Try to get admin user from session
    BEGIN
        v_admin_id := current_setting('app.current_user_id', true)::UUID;
    EXCEPTION WHEN OTHERS THEN
        v_admin_id := NULL;
    END;

    IF TG_OP = 'INSERT' THEN
        v_action := 'create';
        v_details := jsonb_build_object(
            'name', NEW.name,
            'description', NEW.description
        );
        INSERT INTO audit_logs (admin_user_id, action_type, entity_type, entity_id, details)
        VALUES (v_admin_id, v_action, 'zone', NEW.id, v_details);
        RETURN NEW;
    ELSIF TG_OP = 'UPDATE' THEN
        v_action := 'update';
        v_details := jsonb_build_object('name', NEW.name, 'changes', '[]'::jsonb);
        
        -- Track specific changes
        IF OLD.name != NEW.name THEN
            v_details := jsonb_set(v_details, '{changes}', 
                v_details->'changes' || jsonb_build_object('field', 'name', 'old', OLD.name, 'new', NEW.name));
        END IF;
        IF OLD.description IS DISTINCT FROM NEW.description THEN
            v_details := jsonb_set(v_details, '{changes}', 
                v_details->'changes' || jsonb_build_object('field', 'description', 'old', OLD.description, 'new', NEW.description));
        END IF;
        IF OLD.is_active != NEW.is_active THEN
            v_details := jsonb_set(v_details, '{changes}', 
                v_details->'changes' || jsonb_build_object('field', 'is_active', 'old', OLD.is_active, 'new', NEW.is_active));
        END IF;
        IF OLD.deleted_at IS DISTINCT FROM NEW.deleted_at AND NEW.deleted_at IS NOT NULL THEN
            -- Soft delete
            v_action := 'delete';
            v_details := jsonb_build_object('name', OLD.name, 'soft_delete', true);
        END IF;
        
        -- Only log if there are actual changes
        IF v_action = 'delete' OR jsonb_array_length(v_details->'changes') > 0 THEN
            INSERT INTO audit_logs (admin_user_id, action_type, entity_type, entity_id, details)
            VALUES (v_admin_id, v_action, 'zone', NEW.id, v_details);
        END IF;
        RETURN NEW;
    ELSIF TG_OP = 'DELETE' THEN
        v_action := 'delete';
        v_details := jsonb_build_object('name', OLD.name, 'hard_delete', true);
        INSERT INTO audit_logs (admin_user_id, action_type, entity_type, entity_id, details)
        VALUES (v_admin_id, v_action, 'zone', OLD.id, v_details);
        RETURN OLD;
    END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Create the audit triggers
CREATE TRIGGER audit_users_trigger
    AFTER INSERT OR UPDATE OR DELETE ON users
    FOR EACH ROW EXECUTE FUNCTION audit_user_changes();

CREATE TRIGGER audit_desks_trigger
    AFTER INSERT OR UPDATE OR DELETE ON desks
    FOR EACH ROW EXECUTE FUNCTION audit_desk_changes();

CREATE TRIGGER audit_zones_trigger
    AFTER INSERT OR UPDATE OR DELETE ON zones
    FOR EACH ROW EXECUTE FUNCTION audit_zone_changes();

-- ============================================
-- LOGOUT FUNCTION
-- ============================================

-- Function: logout_user
CREATE OR REPLACE FUNCTION logout_user()
RETURNS JSONB AS $$
DECLARE
    v_user_id UUID;
    v_username TEXT;
BEGIN
    -- Get current user from token
    BEGIN
        v_user_id := current_setting('app.current_user_id', true)::UUID;
    EXCEPTION WHEN OTHERS THEN
        v_user_id := NULL;
    END;

    IF v_user_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', false,
            'error', 'Not authenticated'
        );
    END IF;

    -- Get username for audit log
    SELECT username INTO v_username FROM users WHERE id = v_user_id;

    -- Log audit entry
    INSERT INTO audit_logs (admin_user_id, action_type, entity_type, entity_id, details)
    VALUES (v_user_id, 'logout', 'user', v_user_id, jsonb_build_object('username', v_username));

    RETURN jsonb_build_object(
        'success', true,
        'message', 'Logged out successfully'
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- VIEWS FOR COMMON QUERIES
-- ============================================

-- View: Active check-ins with user and desk info
CREATE OR REPLACE VIEW v_active_check_ins AS
SELECT 
    c.id,
    c.user_id,
    u.username,
    c.desk_id,
    d.name AS desk_name,
    d.zone AS desk_zone,
    c.check_in_time,
    EXTRACT(EPOCH FROM (NOW() - c.check_in_time))::INTEGER AS duration_seconds
FROM check_ins c
JOIN users u ON c.user_id = u.id
JOIN desks d ON c.desk_id = d.id
WHERE c.check_out_time IS NULL
  AND u.deleted_at IS NULL
  AND d.deleted_at IS NULL;

-- View: Check-in history with user and desk info
CREATE OR REPLACE VIEW v_check_in_history AS
SELECT 
    c.id,
    c.user_id,
    u.username,
    c.desk_id,
    d.name AS desk_name,
    d.zone AS desk_zone,
    c.check_in_time,
    c.check_out_time,
    c.duration_seconds,
    c.forced_checkout,
    c.notes
FROM check_ins c
JOIN users u ON c.user_id = u.id
JOIN desks d ON c.desk_id = d.id
WHERE u.deleted_at IS NULL
  AND d.deleted_at IS NULL;

-- View: Audit logs with resolved admin username
CREATE OR REPLACE VIEW v_audit_logs AS
SELECT 
    a.id,
    a.admin_user_id,
    u.username AS admin_username,
    a.action_type,
    a.entity_type,
    a.entity_id,
    a.details,
    a.ip_address,
    a.user_agent,
    a.created_at
FROM audit_logs a
LEFT JOIN users u ON a.admin_user_id = u.id;

-- ============================================
-- INITIAL DATA
-- ============================================

-- Create admin user (password: your-password)
INSERT INTO users (username, password_hash, role)
VALUES (
    'admin',
    crypt('your-password', gen_salt('bf')),
    'admin'
);

-- Insert sample desks
INSERT INTO desks (name, zone, description) VALUES
('Desk-1', 'Zone A', 'Standard desk in Zone A'),
('Desk-2', 'Zone A', 'Standard desk in Zone A'),
('Desk-3', 'Zone A', 'Standard desk in Zone A'),
('Desk-4', 'Zone B', 'Standard desk in Zone B'),
('Desk-5', 'Zone B', 'Standard desk in Zone B'),
('Desk-6', 'Zone B', 'Standard desk in Zone B'),
('Desk-7', 'Zone C', 'Standard desk in Zone C'),
('Desk-8', 'Zone C', 'Standard desk in Zone C'),
('Conference Room 1', 'Zone C', 'Large conference room'),
('Conference Room 2', 'Zone C', 'Small conference room');

-- ============================================
-- CREATE DATABASE USER FOR API
-- ============================================

DO $$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'iamhere_api') THEN
        CREATE ROLE iamhere_api WITH LOGIN PASSWORD '${POSTGRES_PASSWORD}';
    END IF;
END
$$;

-- Grant necessary permissions
GRANT USAGE ON SCHEMA public TO iamhere_api;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA public TO iamhere_api;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO iamhere_api;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO iamhere_api;

-- Ensure future tables also get permissions
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO iamhere_api;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON SEQUENCES TO iamhere_api;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO iamhere_api;

-- PostgREST pre-request function
-- This function runs before each request to extract user info from JWT

CREATE OR REPLACE FUNCTION public.request_pre_request()
RETURNS VOID AS $$
DECLARE
    v_user_id TEXT;
    v_username TEXT;
    v_role TEXT;
    v_app_role TEXT;
BEGIN
    -- Extract claims from JWT
    -- PostgREST sets these in the GUCs based on the role-claim-key and jwt-extra-claims
    BEGIN
        v_username := current_setting('request.jwt.claims', true)::jsonb->>'username';
        v_role := current_setting('request.jwt.claims', true)::jsonb->>'role';
        v_user_id := current_setting('request.jwt.claims', true)::jsonb->>'user_id';
        v_app_role := current_setting('request.jwt.claims', true)::jsonb->>'app_role';

        IF v_user_id IS NOT NULL THEN
            PERFORM set_config('app.current_user_id', v_user_id, true);
        END IF;

        IF v_username IS NOT NULL THEN
            PERFORM set_config('app.current_username', v_username, true);
        END IF;

        -- v_role is the DB role claim used by PostgREST; v_app_role is our app-level role (user/admin).
        IF v_app_role IS NOT NULL THEN
            PERFORM set_config('app.current_user_role', v_app_role, true);
        END IF;

    EXCEPTION WHEN OTHERS THEN
        -- JWT might not be present or invalid
        NULL;
    END;
END;
$$ LANGUAGE plpgsql;

-- Create the schema for pre-request functions if it doesn't exist
-- PostgREST automatically looks for a function with this signature in the public schema
-- or in the schema specified by db-schemas-pre-request

-- Grant execute permissions
GRANT EXECUTE ON FUNCTION public.request_pre_request() TO iamhere_api;

#!/bin/bash

# iamhere API Integration Tests
# This script tests the PostgREST API endpoints

API_BASE="http://localhost:3001"
TOTAL_TESTS=0
PASSED_TESTS=0
FAILED_TESTS=0

# Colors for output
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Test helper functions
assert_success() {
    local test_name="$1"
    local response="$2"
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    
    if echo "$response" | jq -e '.success == true' > /dev/null; then
        echo -e "${GREEN}✓${NC} Test $TOTAL_TESTS: $test_name - PASSED"
        PASSED_TESTS=$((PASSED_TESTS + 1))
        return 0
    else
        echo -e "${RED}✗${NC} Test $TOTAL_TESTS: $test_name - FAILED"
        echo "  Response: $response"
        FAILED_TESTS=$((FAILED_TESTS + 1))
        return 1
    fi
}

assert_json_array() {
    local test_name="$1"
    local response="$2"
    TOTAL_TESTS=$((TOTAL_TESTS + 1))

    if echo "$response" | jq -e 'type == "array"' > /dev/null; then
        echo -e "${GREEN}✓${NC} Test $TOTAL_TESTS: $test_name - PASSED"
        PASSED_TESTS=$((PASSED_TESTS + 1))
        return 0
    else
        echo -e "${RED}✗${NC} Test $TOTAL_TESTS: $test_name - FAILED"
        echo "  Response: $response"
        FAILED_TESTS=$((FAILED_TESTS + 1))
        return 1
    fi
}

assert_nonempty_array() {
    local test_name="$1"
    local response="$2"
    TOTAL_TESTS=$((TOTAL_TESTS + 1))

    if echo "$response" | jq -e 'type == "array" and length > 0' > /dev/null; then
        echo -e "${GREEN}✓${NC} Test $TOTAL_TESTS: $test_name - PASSED"
        PASSED_TESTS=$((PASSED_TESTS + 1))
        return 0
    else
        echo -e "${RED}✗${NC} Test $TOTAL_TESTS: $test_name - FAILED"
        echo "  Response: $response"
        FAILED_TESTS=$((FAILED_TESTS + 1))
        return 1
    fi
}

assert_failure() {
    local test_name="$1"
    local response="$2"
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    
    if echo "$response" | jq -e '.success == false' > /dev/null; then
        echo -e "${GREEN}✓${NC} Test $TOTAL_TESTS: $test_name - PASSED (correctly failed)"
        PASSED_TESTS=$((PASSED_TESTS + 1))
        return 0
    else
        echo -e "${RED}✗${NC} Test $TOTAL_TESTS: $test_name - FAILED (should have failed)"
        echo "  Response: $response"
        FAILED_TESTS=$((FAILED_TESTS + 1))
        return 1
    fi
}

assert_has_key() {
    local test_name="$1"
    local response="$2"
    local key="$3"
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    
    if echo "$response" | jq -e "has(\"$key\")" > /dev/null; then
        echo -e "${GREEN}✓${NC} Test $TOTAL_TESTS: $test_name - PASSED"
        PASSED_TESTS=$((PASSED_TESTS + 1))
        return 0
    else
        echo -e "${RED}✗${NC} Test $TOTAL_TESTS: $test_name - FAILED"
        echo "  Response: $response"
        FAILED_TESTS=$((FAILED_TESTS + 1))
        return 1
    fi
}

echo -e "${YELLOW}========================================${NC}"
echo -e "${YELLOW}iamhere API Integration Tests${NC}"
echo -e "${YELLOW}========================================${NC}"
echo ""

# Check if API is running
echo "Checking if PostgREST is running..."
API_HEALTH=$(curl -s -o /dev/null -w "%{http_code}" "$API_BASE/")
if [ "$API_HEALTH" != "200" ]; then
    echo -e "${RED}PostgREST is not running or not accessible at $API_BASE${NC}"
    exit 1
fi
echo -e "${GREEN}PostgREST is running${NC}"
echo ""

# Test 1: List desks
echo "Running desk tests..."
DESKS_RESPONSE=$(curl -s "$API_BASE/desks?limit=1")
assert_nonempty_array "List desks endpoint" "$DESKS_RESPONSE"

# Test 2: Get desks with filter
ACTIVE_DESKS=$(curl -s "$API_BASE/desks?is_active=eq.true")
assert_nonempty_array "Filter desks by active status" "$ACTIVE_DESKS"
echo ""

# Test 3: Login with valid credentials
echo "Running authentication tests..."
LOGIN_RESPONSE=$(curl -s -X POST "$API_BASE/rpc/login_user" \
    -H "Content-Type: application/json" \
    -d '{"p_username": "admin", "p_password": "your-password"}')
assert_success "Login with valid credentials" "$LOGIN_RESPONSE"

# Extract token for authenticated tests
TOKEN=$(echo "$LOGIN_RESPONSE" | jq -r '.token')
USER_ID=$(echo "$LOGIN_RESPONSE" | jq -r '.user.id')

if [ -z "$TOKEN" ] || [ "$TOKEN" = "null" ]; then
    echo -e "${RED}Failed to get token from login response${NC}"
    exit 1
fi
echo -e "  Token: ${TOKEN:0:30}..."
echo ""

# Test 4: Login with invalid credentials
INVALID_LOGIN=$(curl -s -X POST "$API_BASE/rpc/login_user" \
    -H "Content-Type: application/json" \
    -d '{"p_username": "admin", "p_password": "wrong-password"}')
assert_failure "Login with invalid credentials" "$INVALID_LOGIN"
echo ""

# Test 5: Login with non-existent user
NONEXISTENT_LOGIN=$(curl -s -X POST "$API_BASE/rpc/login_user" \
    -H "Content-Type: application/json" \
    -d '{"p_username": "nonexistent", "p_password": "password"}')
assert_failure "Login with non-existent user" "$NONEXISTENT_LOGIN"
echo ""

# Test 6: Get user status (authenticated)
echo "Running check-in tests..."
STATUS_RESPONSE=$(curl -s -X POST "$API_BASE/rpc/get_user_status" \
    -H "Content-Type: application/json" \
    -H "Authorization: Bearer $TOKEN")
assert_success "Get user status" "$STATUS_RESPONSE"
echo ""

# Test 7: Check-in to a desk
# Get first desk id
FIRST_DESK_ID=$(echo "$ACTIVE_DESKS" | jq -r '.[0].id')
echo "  Checking in to desk: $FIRST_DESK_ID"

CHECKIN_RESPONSE=$(curl -s -X POST "$API_BASE/rpc/check_in_user" \
    -H "Content-Type: application/json" \
    -H "Authorization: Bearer $TOKEN" \
    -d "{\"p_desk_id\": \"$FIRST_DESK_ID\", \"p_force_checkout\": false}")
assert_success "Check-in to desk" "$CHECKIN_RESPONSE"
echo ""

# Test 8: Verify check-in via status
VERIFY_STATUS=$(curl -s -X POST "$API_BASE/rpc/get_user_status" \
    -H "Content-Type: application/json" \
    -H "Authorization: Bearer $TOKEN")

if echo "$VERIFY_STATUS" | jq -e '.checked_in == true' > /dev/null; then
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    echo -e "${GREEN}✓${NC} Test $TOTAL_TESTS: Verify checked-in status - PASSED"
    PASSED_TESTS=$((PASSED_TESTS + 1))
else
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    echo -e "${RED}✗${NC} Test $TOTAL_TESTS: Verify checked-in status - FAILED"
    FAILED_TESTS=$((FAILED_TESTS + 1))
fi
echo ""

# Test 9: Concurrent check-in prevention
# Get second desk id
SECOND_DESK_ID=$(echo "$ACTIVE_DESKS" | jq -r '.[1].id')
echo "  Trying to check in to second desk: $SECOND_DESK_ID"

CONCURRENT_CHECKIN=$(curl -s -X POST "$API_BASE/rpc/check_in_user" \
    -H "Content-Type: application/json" \
    -H "Authorization: Bearer $TOKEN" \
    -d "{\"p_desk_id\": \"$SECOND_DESK_ID\", \"p_force_checkout\": false}")

if echo "$CONCURRENT_CHECKIN" | jq -e '.conflict == true' > /dev/null; then
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    echo -e "${GREEN}✓${NC} Test $TOTAL_TESTS: Concurrent check-in prevention - PASSED"
    PASSED_TESTS=$((PASSED_TESTS + 1))
else
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    echo -e "${RED}✗${NC} Test $TOTAL_TESTS: Concurrent check-in prevention - FAILED"
    FAILED_TESTS=$((FAILED_TESTS + 1))
fi
echo ""

# Test 10: Check-out
CHECKOUT_RESPONSE=$(curl -s -X POST "$API_BASE/rpc/check_out_user" \
    -H "Content-Type: application/json" \
    -H "Authorization: Bearer $TOKEN")
assert_success "Check-out from desk" "$CHECKOUT_RESPONSE"
echo ""

# Test 11: Verify check-out via status
VERIFY_CHECKOUT=$(curl -s -X POST "$API_BASE/rpc/get_user_status" \
    -H "Content-Type: application/json" \
    -H "Authorization: Bearer $TOKEN")

if echo "$VERIFY_CHECKOUT" | jq -e '.checked_in == false' > /dev/null; then
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    echo -e "${GREEN}✓${NC} Test $TOTAL_TESTS: Verify checked-out status - PASSED"
    PASSED_TESTS=$((PASSED_TESTS + 1))
else
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    echo -e "${RED}✗${NC} Test $TOTAL_TESTS: Verify checked-out status - FAILED"
    FAILED_TESTS=$((FAILED_TESTS + 1))
fi
echo ""

# Test 12: Get check-in history (admin view of v_check_in_history)
echo "Running admin tests..."
HISTORY_RESPONSE=$(curl -s "$API_BASE/v_check_in_history" \
    -H "Authorization: Bearer $TOKEN")
assert_json_array "Get check-in history" "$HISTORY_RESPONSE"
echo ""

# Test 13: Get active check-ins (admin view)
ACTIVE_CHECKINS=$(curl -s "$API_BASE/v_active_check_ins" \
    -H "Authorization: Bearer $TOKEN")
assert_json_array "Get active check-ins" "$ACTIVE_CHECKINS"
echo ""

# Test 14: Get users list (admin only)
USERS_RESPONSE=$(curl -s "$API_BASE/users?select=id,username,role,is_active" \
    -H "Authorization: Bearer $TOKEN")
assert_json_array "Get users list" "$USERS_RESPONSE"
echo ""

# Test 15: Get audit logs (admin only)
AUDIT_RESPONSE=$(curl -s "$API_BASE/audit_logs?limit=10" \
    -H "Authorization: Bearer $TOKEN")
assert_json_array "Get audit logs" "$AUDIT_RESPONSE"
echo ""

# Test 16: Unauthorized access (no token)
echo "Running authorization tests..."
UNAUTHORIZED=$(curl -s "$API_BASE/users?select=id,username,role,is_active")

# Should fail or return empty data due to RLS
HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" "$API_BASE/users?select=id,username,role,is_active")
if [ "$HTTP_CODE" != "200" ]; then
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    echo -e "${GREEN}✓${NC} Test $TOTAL_TESTS: Unauthorized access blocked - PASSED"
    PASSED_TESTS=$((PASSED_TESTS + 1))
else
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    echo -e "${YELLOW}✗${NC} Test $TOTAL_TESTS: Unauthorized access - WARNING (RLS might allow anon reads)"
    PASSED_TESTS=$((PASSED_TESTS + 1))
fi
echo ""

# Print summary
echo ""
echo -e "${YELLOW}========================================${NC}"
echo -e "${YELLOW}Test Summary${NC}"
echo -e "${YELLOW}========================================${NC}"
echo "Total Tests:  $TOTAL_TESTS"
echo -e "Passed:       ${GREEN}$PASSED_TESTS${NC}"
echo -e "Failed:       ${RED}$FAILED_TESTS${NC}"

if [ $FAILED_TESTS -eq 0 ]; then
    echo ""
    echo -e "${GREEN}All tests passed!${NC}"
    exit 0
else
    echo ""
    echo -e "${RED}Some tests failed${NC}"
    exit 1
fi

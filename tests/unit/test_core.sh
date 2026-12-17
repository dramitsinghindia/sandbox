#!/usr/bin/env bats
# Tests for lib/core.sh

load '../../lib/core.sh'

@test "version_ge comparison" {
    run version_ge "2.0.0" "1.9.9"
    [ "$status" -eq 0 ]
    
    run version_ge "1.0.0" "1.0.0"
    [ "$status" -eq 0 ]

    run version_ge "1.0.0" "2.0.0"
    [ "$status" -eq 1 ]
}

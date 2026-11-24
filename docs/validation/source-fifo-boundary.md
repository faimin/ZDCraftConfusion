# Source FIFO preflight evidence

Inspection raised a hypothesis that a scanned source subsequently replaced with FIFO could block RefactorCoordinator's FileHandle read. An isolated test replaces the file before generation and verifies `.sourceUnreadable`, no candidate and zero backend calls. It passed immediately: existing ChangeValidator regular-file preflight already rejects this case. No production fix was made, and this is not a RED→GREEN claim.

`rtk proxy swift test --filter replacedFIFOIsRejectedBeforeBackendInvocation`: 1 passed. This fixture does not reproduce a concurrent replacement between path validation and open; descriptor-relative/no-follow read hardening remains a separate consideration. Latest preceding full suite: 261 passed; this additional test is not part of that count. No real project, model or provider request used.

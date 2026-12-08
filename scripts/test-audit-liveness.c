// Read-only libproc integration test; creates/reaps only its own child process.
#include "../NetworkFilter/Sources/AuditToken.h"
#include <mach/mach.h>
#include <bsm/libbsm.h>
#include <sys/wait.h>
#include <unistd.h>
#include <assert.h>
#include <stdio.h>

static audit_token_t current_token(void) {
    audit_token_t token;
    mach_msg_type_number_t size = TASK_AUDIT_TOKEN_COUNT;
    assert(task_info(mach_task_self(), TASK_AUDIT_TOKEN, (task_info_t)&token, &size) == KERN_SUCCESS);
    return token;
}

int main(void) {
    audit_token_t own = current_token();
    assert(ccw_audit_liveness(&own, sizeof(own)) == 1);
    assert(ccw_audit_liveness(NULL, 0) == -1);
    audit_token_t stale = own;
    stale.val[7]--; // Fixture only: Apple's XNU test likewise alters idversion.
    assert(ccw_audit_liveness(&stale, sizeof(stale)) == -1);
    int pipefd[2];
    assert(pipe(pipefd) == 0);
    pid_t child = fork();
    assert(child >= 0);
    if (child == 0) {
        close(pipefd[0]);
        audit_token_t token = current_token();
        assert(write(pipefd[1], &token, sizeof(token)) == sizeof(token));
        close(pipefd[1]);
        _exit(0);
    }
    close(pipefd[1]);
    audit_token_t dead;
    assert(read(pipefd[0], &dead, sizeof(dead)) == sizeof(dead));
    close(pipefd[0]);
    int status;
    assert(waitpid(child, &status, 0) == child && WIFEXITED(status));
    assert(ccw_audit_liveness(&dead, sizeof(dead)) == 0);
    puts("AUDIT_LIVENESS_OK: live, invalid, mismatched-live-retained, exited-child");
}

// Cross-platform anchor and Windows SChannel/WinSock2 C helpers for CWinSecurity.
#include "CWinSecurity.h"

int woozy_cwinsecurity_anchor(void) {
    return 0;
}

#ifdef _WIN32
#include <string.h>

DWORD woozy_wsa_wait_event_0(void) {
    return (DWORD)WSA_WAIT_EVENT_0;
}

int woozy_so_exclusiveaddruse(void) {
    return (int)SO_EXCLUSIVEADDRUSE;
}

SECURITY_STATUS woozy_acquire_schannel_tls12_client_creds(CredHandle *outCredHandle, TimeStamp *outExpiry) {
    SECURITY_STATUS status = SEC_E_UNSUPPORTED_FUNCTION;
    WCHAR pkg[] = UNISP_NAME_W;
    DWORD flags = SCH_CRED_NO_DEFAULT_CREDS | SCH_CRED_MANUAL_CRED_VALIDATION | SCH_USE_STRONG_CRYPTO;

#ifdef SCH_CREDENTIALS_VERSION
    TLS_PARAMETERS tlsParams;
    memset(&tlsParams, 0, sizeof(tlsParams));
    tlsParams.grbitDisabledProtocols =
        SP_PROT_SSL2_CLIENT | SP_PROT_SSL3_CLIENT | SP_PROT_TLS1_0_CLIENT | SP_PROT_TLS1_1_CLIENT;

    SCH_CREDENTIALS schCred;
    memset(&schCred, 0, sizeof(schCred));
    schCred.dwVersion = SCH_CREDENTIALS_VERSION;
    schCred.dwFlags = flags;
    schCred.cTlsParameters = 1;
    schCred.pTlsParameters = &tlsParams;

    status = AcquireCredentialsHandleW(
        NULL,
        pkg,
        SECPKG_CRED_OUTBOUND,
        NULL,
        &schCred,
        NULL,
        NULL,
        outCredHandle,
        outExpiry
    );
#endif

    if (status == SEC_E_INVALID_TOKEN || status == SEC_E_UNSUPPORTED_FUNCTION) {
        DWORD attempts[2] = {
            SP_PROT_TLS1_2_CLIENT | 0x00002000u, /* TLS 1.2 + TLS 1.3 */
            SP_PROT_TLS1_2_CLIENT
        };
        for (int i = 0; i < 2; i++) {
            SCHANNEL_CRED legacy;
            memset(&legacy, 0, sizeof(legacy));
            legacy.dwVersion = SCHANNEL_CRED_VERSION;
            legacy.grbitEnabledProtocols = attempts[i];
            legacy.dwFlags = flags;
            status = AcquireCredentialsHandleW(
                NULL,
                pkg,
                SECPKG_CRED_OUTBOUND,
                NULL,
                &legacy,
                NULL,
                NULL,
                outCredHandle,
                outExpiry
            );
            if (status == SEC_E_OK) {
                break;
            }
        }
    }

    return status;
}
#endif

// Umbrella C header exposing Windows SSPI/SChannel, CryptoAPI, Credential Manager, SDDL, and WinSock2 APIs to Swift on Windows.
#ifndef WOOZY_CWINSECURITY_H
#define WOOZY_CWINSECURITY_H

#ifdef _WIN32
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#ifndef NTDDI_VERSION
#define NTDDI_VERSION 0x0A00000C
#endif
#ifndef SCHANNEL_USE_BLACKLISTS
#define SCHANNEL_USE_BLACKLISTS 1
#endif
#ifndef SECURITY_WIN32
#define SECURITY_WIN32 1
#endif

#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <subauth.h>
#include <wincrypt.h>
#include <wincred.h>
#include <sddl.h>
#include <sspi.h>
#include <schannel.h>

typedef HANDLE WOOZY_WSAEVENT;

DWORD woozy_wsa_wait_event_0(void);
int woozy_so_exclusiveaddruse(void);
SECURITY_STATUS woozy_acquire_schannel_tls12_client_creds(CredHandle *outCredHandle, TimeStamp *outExpiry);
#endif

#endif /* WOOZY_CWINSECURITY_H */

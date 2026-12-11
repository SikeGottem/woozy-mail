// Umbrella C header exposing Windows SSPI/SChannel, CryptoAPI, Credential Manager, SDDL, and WinSock2 APIs to Swift on Windows.
#ifndef WOOZY_CWINSECURITY_H
#define WOOZY_CWINSECURITY_H

#ifdef _WIN32
#ifndef SECURITY_WIN32
#define SECURITY_WIN32 1
#endif

#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <wincrypt.h>
#include <wincred.h>
#include <sddl.h>
#include <sspi.h>
#include <schannel.h>
#endif

#endif /* WOOZY_CWINSECURITY_H */

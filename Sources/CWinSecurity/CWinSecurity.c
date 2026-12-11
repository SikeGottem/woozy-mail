// Non-empty anchor translation unit so SwiftPM compiles CWinSecurity cleanly across macOS, Linux, and Windows.
#include "CWinSecurity.h"

int woozy_cwinsecurity_anchor(void) {
    return 0;
}

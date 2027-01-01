#import "PacketTunnelBridge.h"
#import <sys/socket.h>
#import <sys/ioctl.h>
#import <unistd.h>
#import <string.h>
#import <os/proc.h>

// Darwin kernel control definitions omitted from iphoneos public headers
#ifndef AF_SYSTEM
#define AF_SYSTEM 32
#endif

#ifndef AF_SYS_CONTROL
#define AF_SYS_CONTROL 2
#endif

#ifndef SYSPROTO_CONTROL
#define SYSPROTO_CONTROL 2
#endif

#ifndef CTLIOCGINFO
#define CTLIOCGINFO 0xc0644e03UL
#endif

struct cvn_ctl_info {
    u_int32_t ctl_id;
    char      ctl_name[96];
};

struct cvn_sockaddr_ctl {
    u_char    sc_len;
    u_char    sc_family;
    u_int16_t ss_sysaddr;
    u_int32_t sc_id;
    u_int32_t sc_unit;
    u_int32_t sc_reserved[5];
};

int32_t CVNFindTunnelFileDescriptor(NEPacketTunnelFlow * _Nullable packetFlow) {
    // Strategy 1: Safe ObjC @try/@catch KVC lookup on packetFlow
    if (packetFlow != nil) {
        @try {
            id val = [packetFlow valueForKeyPath:@"socket.fileDescriptor"];
            if ([val isKindOfClass:[NSNumber class]]) {
                int32_t kvcFd = [(NSNumber *)val intValue];
                if (kvcFd > 0) {
                    return kvcFd;
                }
            }
        } @catch (NSException *exception) {
            // Ignored on iOS versions where KVC path is hidden; fall through to kernel control scan.
        }
    }

    // Strategy 2: Standard WireGuard-style com.apple.net.utun_control descriptor scan
    struct cvn_ctl_info ctlInfo;
    memset(&ctlInfo, 0, sizeof(ctlInfo));
    strncpy(ctlInfo.ctl_name, "com.apple.net.utun_control", sizeof(ctlInfo.ctl_name) - 1);

    for (int32_t fd = 0; fd < 1024; fd++) {
        struct cvn_sockaddr_ctl addr;
        socklen_t len = sizeof(addr);
        memset(&addr, 0, sizeof(addr));

        if (getsockname(fd, (struct sockaddr *)&addr, &len) == 0) {
            if (addr.sc_family == AF_SYSTEM && addr.ss_sysaddr == AF_SYS_CONTROL) {
                if (ctlInfo.ctl_id == 0) {
                    if (ioctl(fd, CTLIOCGINFO, &ctlInfo) != 0) {
                        continue;
                    }
                }
                if (addr.sc_id == ctlInfo.ctl_id) {
                    return fd;
                }
            }
        }
    }

    return -1;
}

uint64_t CVNGetAvailableExtensionMemoryBytes(void) {
    if (@available(iOS 13.0, *)) {
        return (uint64_t)os_proc_available_memory();
    }
    return 50ULL * 1024ULL * 1024ULL;
}

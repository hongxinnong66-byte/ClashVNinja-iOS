#import <Foundation/Foundation.h>
#import <NetworkExtension/NetworkExtension.h>

NS_ASSUME_NONNULL_BEGIN

/// Safely locates the active Darwin utun file descriptor inside NEPacketTunnelProvider
/// without importing macOS-only <sys/kern_control.h> and safely catching ObjC KVC exceptions.
int32_t CVNFindTunnelFileDescriptor(NEPacketTunnelFlow * _Nullable packetFlow);

/// Returns remaining memory headroom (in bytes) permitted by iOS Jetsam for this extension process.
uint64_t CVNGetAvailableExtensionMemoryBytes(void);

NS_ASSUME_NONNULL_END

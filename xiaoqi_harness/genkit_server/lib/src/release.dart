const releaseId = '2026-12-11-capability-sync-recovery';
const legacyAndroidReleaseId = '2026-12-08-conversation-notes';
// Network approval scopes and checkpoint data use the same format as this release.
const networkCheckpointReleaseId = '2026-12-09-android-beta';
const apiContractVersion = '54';
String contractMismatch(String? client) =>
    '客户端接口版本 ${client ?? "未提供"} 与服务端 $apiContractVersion 不一致（$releaseId），请重新构建客户端或部署匹配的服务端。';

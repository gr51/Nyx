// 统一校验文档建议名称与 Android 私有缓存绝对路径，不归一化危险输入。
bool isLocalDocumentName(String name) =>
    name.isNotEmpty &&
    name.length <= 240 &&
    name.trim() == name &&
    name != '.' &&
    name != '..' &&
    !name.endsWith('.') &&
    !RegExp(r'[\x00-\x1f\x7f-\x9f/\\:*?"<>|]').hasMatch(name);

bool isLocalBackupPath(String path) =>
    path.startsWith('/') &&
    path.length <= 4096 &&
    !RegExp(r'[\x00-\x1f\x7f-\x9f\\:*?"<>|]').hasMatch(path) &&
    path
        .split('/')
        .skip(1)
        .every((part) => part.isNotEmpty && part != '.' && part != '..');

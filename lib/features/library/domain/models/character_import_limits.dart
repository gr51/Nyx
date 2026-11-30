// 集中定义角色卡导入与编辑共用的字段长度、文件和头像资源上限。
// 字段长度按 Dart String.length（UTF-16 代码单元）计算。
const maxCardNameLength = 160;
const maxCardLabelLength = 160;
const maxCardFieldLength = 64 * 1024;
// 长篇设定与每条开场白保留现有导入支持的长度。
const maxCardLongFieldLength = 512 * 1024;
const maxCardAlternateGreetings = 128;
// 仅统计备选开场白，不包含默认开场白。
const maxCardGreetingsLength = 512 * 1024;

const maxCardFileBytes = 16 * 1024 * 1024;
const maxCardDocumentBytes = 8 * 1024 * 1024;
const maxCardMetadataBytes = 12 * 1024 * 1024;
const maxPortraitDimension = 4096;
const maxPortraitPixels = 12 * 1024 * 1024;

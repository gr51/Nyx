// 定义按深度和顺序插入提示词的公共类型，供对话组装与表格等模块共用。
import 'prompt_role.dart';

/// 缺省排序权重。
const defaultNoteOrder = 100;

/// 插入到对话历史指定深度的提示词片段。
typedef DepthNote = ({int depth, int order, PromptRole role, String text});

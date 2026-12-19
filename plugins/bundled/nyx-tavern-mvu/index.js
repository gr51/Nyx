// 声明 MVU 安全指令、初始变量导入和状态宏规则，由同步公开扩展按会话租约重放。
const pattern = (prefix, suffix) => ({prefix, suffix, ignoreCase: true});

export const replyProjection = Object.freeze({
  id: 'reply-variables',
  messageVariableKey: 'stat_data',
  directivePattern: pattern('<UpdateVariable>', '</UpdateVariable>'),
  syntax: {
    commands: {
      prefix: '_.', operations: {set: 'set', add: 'add', assign: 'assign'},
      allowUndefined: true,
    },
    jsonPatch: {
      operations: {add: 'set', insert: 'insert', replace: 'set', set: 'set', remove: 'remove'},
      wrapper: 'json_patch',
    },
    pathStyle: 'dotOrPointer',
    preserveScalarTuple: true,
    skipMarkup: true,
    stripUnclosed: true,
    trimStripped: true,
    preserveInvalidBase: true,
  },
});

export const ruleInterpreter = Object.freeze({
  id: 'update-variable',
  syntax: {
    blocks: [
      {pattern: pattern('[initvar]', '[/initvar]'), mode: 'initialObject', group: 'initial',
        simpleYaml: true, feature: 'mvu_initvar'},
      {pattern: pattern('<initvar>', '</initvar>'), mode: 'initialObject', group: 'initial',
        simpleYaml: true, feature: 'mvu_initvar'},
      {pattern: pattern('<UpdateVariable>', '</UpdateVariable>'),
        mode: 'operationObject', feature: 'mvu_update_variable'},
    ],
    commands: {
      prefix: '_.', operations: {set: 'set'},
      rootArguments: ['stat_data', 'variables', 'mvu_data'],
      allowOldValue: true, allowPrefixWhitespace: true,
    },
    commandFeature: 'mvu_lodash_set',
    nodeObjectKeys: ['initvar', 'variables'],
    nodeExclusions: {variables: ['helper']},
    labelPatterns: ['[initvar]', '<initvar>'],
    stripKeys: ['$meta'],
    rootWrappers: ['stat_data', 'variables', 'mvu_data'],
    pathPrefixes: ['stat_data.'],
    objectOperations: {$set: 'set', set: 'set', $add: 'add', $increment: 'add', '$增量': 'add'},
    objectFeature: 'initvar_object',
    corruptedTreeFeature: 'mvu_corrupted_tree',
    scriptKeys: ['tavern_helper_scripts', 'TavernHelper_scripts'],
    helperKeys: ['tavern_helper'],
    dynamicIdentifiers: ['SillyTavern'],
    ignoreCase: true,
  },
});

export const statusHud = Object.freeze({
  id: 'mvu-stat-data',
  variableMacro: {
    prefix: '{{get_message_variable::', suffix: '}}', pathPrefix: 'stat_data',
    ownershipPrefix: 'get_message_variable::',
    pathSeparators: ['.', ':', '：'], labelSeparators: [':', '：'],
    ignoreCase: true,
  },
});

export async function activate({sdk: nyx, root}) {
  const registrations = [];
  let closed = false;
  const dispose = async () => {
    if (closed) return;
    closed = true;
    await Promise.allSettled(registrations.reverse().map(item => item.dispose()));
  };
  try {
    registrations.push(await nyx.extensions.registerReplyVariableProjection(replyProjection));
    registrations.push(await nyx.extensions.registerRuleImportInterpreter(ruleInterpreter));
    registrations.push(await nyx.extensions.registerStatusHudSource(statusHud));
    return {dispose};
  } catch (error) {
    await dispose();
    throw error;
  }
}

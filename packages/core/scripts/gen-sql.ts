/** 打印数据库规则（状态变化、结束原因、期限、协议模板），贴进迁移文件的 GENERATED 段。 */
import { rulesSql } from '../src/index.js';

process.stdout.write(rulesSql() + '\n');

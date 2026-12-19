/** 打印 deal_transitions 的插入语句，贴进迁移文件的 GENERATED 段。 */
import { transitionsSql } from '../src/index.js';

process.stdout.write(transitionsSql() + '\n');

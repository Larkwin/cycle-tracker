import { text, type HttpResult } from '../http';

/**
 * Public routes need no signature (design.md, "Sharing Service API"). Only the
 * health check exists so far; `/privacy`, `/i` and the universal-links file
 * come with later work.
 */
export function health(): HttpResult {
  return text(200, 'ok');
}

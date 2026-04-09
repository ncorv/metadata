// yaml_utils.js
// Pure utility functions for the YAML cloud-init editor.
// No DOM, no CodeMirror, no LiveView ... safe to import in tests.
//
// The expanded template is always server-rendered (CloudInitSerializer).
// This module only handles client-side stripping and validation helpers.

export const PLACEHOLDER = '[...]';

// stripPlaceholders
// Convert [...] placeholders to null / empty for YAML validation purposes only.
// Never used for form submission.
export function stripPlaceholders(content) {
  return content
    .replace(/:\s*\[\.\.\.\]/g, ': null')
    .replace(/^\s*-\s*\[\.\.\.\]\s*$/mg, '')
    .replace(/^\s*-\s*\[[^\]]+,[^\]]+\]\s*$/mg, '');
}

// stripToMinimal
// Remove every placeholder line and every parent key that becomes empty as a
// result, producing the cleanest possible YAML with only real user values.
// This is also the value submitted to the server.
export function stripToMinimal(content) {
  const lines = content.split('\n');
  const n = lines.length;

  const indentOf = line => { const m = line.match(/^(\s*)/); return m ? m[1].length : 0; };
  const indents  = lines.map(indentOf);

  // Pass 1: classify each line
  const keep = new Array(n).fill(null); // null = blank, true = keep, false = drop

  for (let i = 0; i < n; i++) {
    const t = lines[i].trim();
    if (t === '')                          { keep[i] = null;  continue; }
    if (t.startsWith('#'))                 { keep[i] = true;  continue; }
    if (/^-\s*\[\.\.\.\]\s*$/.test(t))    { keep[i] = false; continue; }
    if (/^-\s*\[[^\]]+,[^\]]+\]/.test(t)) { keep[i] = false; continue; }
    if (/:\s*\[\.\.\.\]\s*$/.test(t))     { keep[i] = false; continue; }
    keep[i] = true;
  }

  // Pass 2: bottom-up ... drop parent keys whose only children were removed
  for (let i = n - 1; i >= 0; i--) {
    if (keep[i] !== true) continue;
    if (!/:\s*$/.test(lines[i].trim())) continue;

    const myIndent = indents[i];
    let hasKeptChild = false;
    for (let j = i + 1; j < n; j++) {
      if (lines[j].trim() === '') continue;
      if (indents[j] <= myIndent) break;
      if (keep[j] === true) { hasKeptChild = true; break; }
    }
    if (!hasKeptChild) keep[i] = false;
  }

  // Pass 3: assemble, collapsing consecutive blank lines into one
  const out = [];
  let prevBlank = false;
  for (let i = 0; i < n; i++) {
    if (keep[i] === false) continue;
    const blank = lines[i].trim() === '';
    if (blank) {
      if (!prevBlank && out.length > 0) { out.push(''); prevBlank = true; }
    } else {
      out.push(lines[i]);
      prevBlank = false;
    }
  }
  while (out.length > 0 && out[out.length - 1].trim() === '') out.pop();
  return out.join('\n');
}

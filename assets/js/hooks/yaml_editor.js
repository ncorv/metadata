import { EditorView, ViewPlugin, WidgetType, Decoration } from '@codemirror/view';
import { EditorState } from '@codemirror/state';
import { basicSetup } from 'codemirror';
import { yaml } from '@codemirror/lang-yaml';
import jsyaml from 'js-yaml';
import {
  PLACEHOLDER,
  stripPlaceholders,
  stripToMinimal,
} from './yaml_utils.js';

// Find all [...] ranges in the document
function findPlaceholderRanges(doc) {
  const ranges = [];
  const text = doc.toString();
  let pos = 0;
  while (true) {
    const idx = text.indexOf(PLACEHOLDER, pos);
    if (idx === -1) break;
    ranges.push({ from: idx, to: idx + PLACEHOLDER.length });
    pos = idx + PLACEHOLDER.length;
  }
  return ranges;
}

// Placeholder mark decoration plugin
// Scans the document for every [...] and applies an italic-gray mark decoration.
const placeholderMark = Decoration.mark({ class: 'cm-placeholder-value' });

const placeholderPlugin = ViewPlugin.fromClass(class {
  constructor(view) {
    this.decorations = this._build(view);
  }
  update(update) {
    if (update.docChanged) {
      this.decorations = this._build(update.view);
    }
  }
  _build(view) {
    const ranges = findPlaceholderRanges(view.state.doc);
    if (ranges.length === 0) return Decoration.none;
    return Decoration.set(ranges.map(r => placeholderMark.range(r.from, r.to)));
  }
}, { decorations: v => v.decorations });

// Click-to-select placeholder
// When user clicks inside a [...], we select the entire [...] text so their
// next keystroke immediately replaces the placeholder.
const clickSelectExtension = EditorView.domEventHandlers({
  mousedown(event, view) {
    const coords = { x: event.clientX, y: event.clientY };
    const pos = view.posAtCoords(coords, false);
    if (pos === null) return false;

    const text = view.state.doc.toString();
    // Search in a small window around the click position
    const window = 5; // length of '[...]'
    const start = Math.max(0, pos - window);
    const end = Math.min(text.length, pos + window);

    for (let i = start; i <= end - window; i++) {
      if (text.slice(i, i + window) === PLACEHOLDER) {
        // Click is within or adjacent to this placeholder
        if (i <= pos && pos <= i + window) {
          event.preventDefault();
          view.dispatch({
            selection: { anchor: i, head: i + window }
          });
          view.focus();
          return true;
        }
      }
    }
    return false;
  }
});

// Cursor enters [...]: auto-select
// When cursor moves into the middle of [...] (via arrow keys), select it.
const cursorSelectExtension = EditorView.updateListener.of(update => {
  if (!update.selectionSet || update.docChanged) return;

  const sel = update.state.selection.main;
  // Only act on a collapsed cursor (not already a selection)
  if (!sel.empty) return;

  const pos = sel.from;
  const text = update.state.doc.toString();
  const window = PLACEHOLDER.length;

  // Check if cursor is strictly inside [...] (not at boundaries)
  const start = Math.max(0, pos - window + 1);
  for (let i = start; i <= pos; i++) {
    if (i + window > text.length) break;
    if (text.slice(i, i + window) === PLACEHOLDER) {
      // Cursor is inside this placeholder: from i+1 to i+window-1
      if (i < pos && pos < i + window) {
        update.view.dispatch({
          selection: { anchor: i, head: i + window }
        });
        return;
      }
    }
  }
});

// LiveView Hook
const YamlEditorHook = {
  mounted() {
    const wrapper = this.el;
    const initialYaml = wrapper.dataset.initialYaml || '';
    const initialDoc  = stripToMinimal(initialYaml);

    // State ... default is MINIMIZED on first load
    this._isMinimized = true;
    this._lastInitialYaml = initialYaml; // used in updated() to detect server-side changes
    wrapper.classList.add('yaml-editor-minimized');

    // Floating Minimize/Expand button
    const self = this;
    this._miniBtn = document.createElement('button');
    this._miniBtn.type = 'button';
    this._miniBtn.className = 'yaml-mini-btn yaml-mini-btn--minimized';
    this._miniBtn.textContent = '⊕ Expand';
    this._miniBtn.setAttribute('aria-label', 'Expand YAML editor');
    this._miniBtn.addEventListener('click', () => self._toggleMinimize());
    document.body.appendChild(this._miniBtn);

    // Track card boundary
    // Walk up to the nearest .card container; fall back to the wrapper itself.
    this._cardEl = wrapper.closest('.card') || wrapper;
    this._posHandler = () => self._updateBtnPos();
    window.addEventListener('scroll', this._posHandler, { passive: true });
    window.addEventListener('resize', this._posHandler, { passive: true });
    // Position after the first paint (offsetWidth needs layout to be done)
    requestAnimationFrame(() => self._updateBtnPos());

    // Validation capsule
    this.capsule = document.createElement('div');
    this.capsule.className = 'yaml-validation-capsule yaml-capsule-valid';
    this.capsule.textContent = '✓ Valid';
    wrapper.appendChild(this.capsule);

    // Editor container
    const editorContainer = document.createElement('div');
    editorContainer.className = 'yaml-editor-container';
    wrapper.appendChild(editorContainer);

    this.editor = new EditorView({
      state: EditorState.create({
        doc: initialDoc,
        extensions: [
          basicSetup,
          yaml(),
          placeholderPlugin,
          clickSelectExtension,
          cursorSelectExtension,
          EditorView.theme({
            '&': {
              fontFamily: "ui-monospace, 'Cascadia Code', 'Cascadia Mono', Consolas, monospace",
              fontSize: '13px',
            },
            '.cm-content': {
              fontFamily: "ui-monospace, 'Cascadia Code', 'Cascadia Mono', Consolas, monospace",
              lineHeight: '1.65',
              caretColor: '#1b3a5c',
            },
            '.cm-line': {
              padding: '0 6px',
            },
            '.cm-placeholder-value': {
              color: 'rgba(108, 117, 125, 0.55)',
              fontStyle: 'italic',
            },
          }),
          EditorView.updateListener.of(update => {
            // Expand editor on first focus
            if (update.focusChanged && update.view.hasFocus) {
              wrapper.classList.add('yaml-editor-expanded');
            }
            // Re-validate and sync hidden input on content change
            if (update.docChanged) {
              // Always post only the minimal (no-placeholder) YAML
              if (self._hiddenInput) {
                self._hiddenInput.value = stripToMinimal(update.view.state.doc.toString());
              }
              clearTimeout(self._validateTimer);
              self._validateTimer = setTimeout(() => self._validate(), 100);
            }
          })
        ]
      }),
      parent: editorContainer
    });

    // Wire up hidden input sync
    this._hiddenInput = wrapper.querySelector('input[name="config[yaml_content]"]');

    const form = wrapper.closest('form');
    if (form) {
      this._submitHandler = () => {
        if (self._hiddenInput) {
          // Always submit the minimal YAML ... no placeholders, no empty parent keys
          self._hiddenInput.value = stripToMinimal(self.editor.state.doc.toString());
        }
      };
      form.addEventListener('submit', this._submitHandler);
    }

    this._validate();
    this._registerExpandHandler();
  },

  // Position button on card's left border, clamped to card's visible area
  _updateBtnPos() {
    if (!this._miniBtn || !this._cardEl) return;
    const rect   = this._cardEl.getBoundingClientRect();
    const btnW   = 99; // fixed width matching "⊖ Minimize" label ... never reflows
    const btnH   = this._miniBtn.offsetHeight || 36;

    // Horizontally: right edge of button flush with card's left border line
    const left = rect.left - btnW;

    // Vertically: center of viewport, clamped to stay within the card's bounds
    const viewCenter = window.innerHeight / 2;
    const minTop = rect.top    + btnH / 2;
    const maxTop = rect.bottom - btnH / 2;
    const top    = Math.max(minTop, Math.min(maxTop, viewCenter));

    this._miniBtn.style.left      = `${left}px`;
    this._miniBtn.style.top       = `${top}px`;
    this._miniBtn.style.transform = 'translateY(-50%)';
  },

  // Toggle minimize / expand
  _toggleMinimize() {
    if (!this.editor) return;

    if (!this._isMinimized) {
      // Minimize: strip placeholders from whatever is currently shown
      const minimal = stripToMinimal(this.editor.state.doc.toString());
      this.editor.dispatch({
        changes: { from: 0, to: this.editor.state.doc.length, insert: minimal }
      });
      this._isMinimized = true;
      this._miniBtn.textContent = '⊕ Expand';
      this._miniBtn.setAttribute('aria-label', 'Expand YAML editor');
      this._miniBtn.classList.add('yaml-mini-btn--minimized');
      this.el.classList.add('yaml-editor-minimized');
    } else {
      // Expand: ask the server to re-render the full template with current
      // values. The server runs CloudInitSerializer.to_full_template so blank
      // lines, key order, and structure are always consistent.
      const minimal = this.editor.state.doc.toString();
      this.pushEvent('expand_yaml', { yaml: minimal });
      // Editor is updated when the server responds with 'expanded_yaml'.
    }
  },

  // Handle server expand response
  _registerExpandHandler() {
    this.handleEvent('expanded_yaml', ({ yaml }) => {
      if (!this.editor) return;
      this._isMinimized = false;
      this._miniBtn.textContent = '⊖ Minimize';
      this._miniBtn.setAttribute('aria-label', 'Minimize YAML editor');
      this._miniBtn.classList.remove('yaml-mini-btn--minimized');
      this.el.classList.remove('yaml-editor-minimized');
      this.editor.dispatch({
        changes: { from: 0, to: this.editor.state.doc.length, insert: yaml }
      });
    });
  },

  _validate() {
    if (!this.editor) return;
    const content = this.editor.state.doc.toString();
    const cleaned = stripPlaceholders(content);

    try {
      jsyaml.load(cleaned);
      this.capsule.className = 'yaml-validation-capsule yaml-capsule-valid';
      this.capsule.textContent = '✓ Valid YAML';
    } catch (e) {
      const line = (e.mark && e.mark.line !== undefined) ? e.mark.line + 1 : '?';
      const reason = e.reason || e.message || 'Syntax error';
      this.capsule.className = 'yaml-validation-capsule yaml-capsule-error';
      this.capsule.textContent = `✗ Line ${line}: ${reason}`;
    }
  },

  updated() {
    // When LiveView re-renders with a new data-initial-yaml (e.g. after an
    // external config change or a server-side reset), show the new full
    // template directly ... no stripping needed since the server already
    // produces the canonical expanded form.
    const newYaml = this.el.dataset.initialYaml || '';
    if (this.editor && newYaml !== this._lastInitialYaml) {
      this._isMinimized = true;
      this._lastInitialYaml = newYaml;
      if (this._miniBtn) {
        this._miniBtn.textContent = '⊕ Expand';
        this._miniBtn.classList.add('yaml-mini-btn--minimized');
      }
      this.el.classList.add('yaml-editor-minimized');
      this.editor.dispatch({
        changes: { from: 0, to: this.editor.state.doc.length, insert: stripToMinimal(newYaml) }
      });
    }
  },

  destroyed() {
    if (this._submitHandler) {
      const form = this.el.closest('form');
      if (form) form.removeEventListener('submit', this._submitHandler);
    }
    if (this._posHandler) {
      window.removeEventListener('scroll', this._posHandler);
      window.removeEventListener('resize', this._posHandler);
    }
    if (this._miniBtn && this._miniBtn.parentNode) {
      this._miniBtn.parentNode.removeChild(this._miniBtn);
    }
    this.editor?.destroy();
    clearTimeout(this._validateTimer);
  }
};

export default YamlEditorHook;

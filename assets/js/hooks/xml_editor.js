import { EditorView } from '@codemirror/view';
import { EditorState } from '@codemirror/state';
import { basicSetup } from 'codemirror';
import { xml } from '@codemirror/lang-xml';

// Client-side XML well-formedness check using the browser's DOMParser
function validateXml(text) {
  if (!text.trim()) return { valid: false, message: 'XML is empty' };
  try {
    const doc = new DOMParser().parseFromString(text, 'text/xml');
    const err = doc.querySelector('parsererror');
    if (err) {
      // Extract a short human-readable message from the parsererror element
      const msg = err.textContent.split('\n').find(l => l.trim()) || 'XML parse error';
      return { valid: false, message: msg.trim() };
    }
    return { valid: true };
  } catch (e) {
    return { valid: false, message: e.message };
  }
}

// LiveView Hook
const XmlEditorHook = {
  mounted() {
    const wrapper = this.el;
    const initialXml = wrapper.dataset.xml || '';

    this._lastXml = initialXml;
    this._hiddenInput = wrapper.querySelector('input[type="hidden"][name="xml"]');

    // Validation capsule
    this._capsule = document.createElement('div');
    this._capsule.className = 'yaml-validation-capsule';  // reuse existing style
    wrapper.insertBefore(this._capsule, wrapper.querySelector('.xml-editor-container'));

    const self = this;

    this.editor = new EditorView({
      state: EditorState.create({
        doc: initialXml,
        extensions: [
          basicSetup,
          xml(),
          EditorView.theme({
            '&': {
              fontFamily: "ui-monospace, 'Cascadia Code', 'Cascadia Mono', Consolas, monospace",
              fontSize: '13px',
              maxHeight: '70vh',
            },
            '.cm-content': {
              fontFamily: "ui-monospace, 'Cascadia Code', 'Cascadia Mono', Consolas, monospace",
              lineHeight: '1.65',
            },
            '.cm-scroller': { overflow: 'auto' },
            '.cm-line': { padding: '0 6px' },
          }),
          EditorView.updateListener.of(update => {
            if (update.docChanged) {
              const text = update.view.state.doc.toString();
              if (self._hiddenInput) self._hiddenInput.value = text;
              clearTimeout(self._validateTimer);
              self._validateTimer = setTimeout(() => self._validate(text), 150);
            }
          }),
        ],
      }),
      parent: wrapper.querySelector('.xml-editor-container'),
    });

    if (this._hiddenInput) this._hiddenInput.value = initialXml;
    this._validate(initialXml);
  },

  _validate(text) {
    if (!this._capsule) return;
    const result = validateXml(text);
    if (result.valid) {
      this._capsule.className = 'yaml-validation-capsule yaml-capsule-valid';
      this._capsule.textContent = '✓ Valid XML';
    } else {
      this._capsule.className = 'yaml-validation-capsule yaml-capsule-error';
      this._capsule.textContent = `✗ ${result.message}`;
    }
  },

  updated() {
    // data-xml is updated by LiveView even inside phx-update="ignore"
    // (attributes are always patched; only children are preserved).
    const newXml = this.el.dataset.xml || '';
    if (this.editor && newXml !== this._lastXml) {
      this._lastXml = newXml;
      this.editor.dispatch({
        changes: { from: 0, to: this.editor.state.doc.length, insert: newXml },
      });
      if (this._hiddenInput) this._hiddenInput.value = newXml;
      this._validate(newXml);
    }
  },

  destroyed() {
    this.editor?.destroy();
    clearTimeout(this._validateTimer);
  },
};

export default XmlEditorHook;

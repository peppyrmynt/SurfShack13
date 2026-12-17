// NTSL highlighting follows Monkestation's Ace editor integration, with local
// drafts and atomic compile actions so pending edits cannot compile stale text.
import 'ace-builds/src-noconflict/mode-text';
import 'ace-builds/src-noconflict/theme-tomorrow_night';
import 'ace-builds/src-noconflict/ext-searchbox';

import ace from 'ace-builds';
import { useEffect, useRef } from 'react';

type Props = {
  value: string;
  onChange: (value: string) => void;
  onCompile: (value: string) => void;
  onSave: (value: string) => void;
};

const TextRules = ace.require(
  'ace/mode/text_highlight_rules',
).TextHighlightRules;
class NtslHighlightRules extends TextRules {
  constructor() {
    super();
    this.$rules = {
      start: [
        { token: 'comment', regex: '//.*$' },
        { token: 'comment', regex: '/\\*', next: 'comment' },
        { token: 'string', regex: '"(?:[^"\\\\]|\\\\.)*"' },
        { token: 'string', regex: "'(?:[^'\\\\]|\\\\.)*'" },
        {
          token: 'keyword',
          regex: '\\b(?:if|else|elseif|def|return|for|while|break|continue)\\b',
        },
        { token: 'variable.language', regex: '\\$[a-zA-Z_][a-zA-Z_0-9]*' },
        {
          token: 'constant.language',
          regex:
            '\\b(?:true|false|null|TRUE|FALSE|PI|E|SQURT2|NORTH|SOUTH|EAST|WEST|channels|filter_types|languages)\\b',
        },
        {
          token: 'support.function',
          regex: '[a-zA-Z_][a-zA-Z_0-9]*(?=\\s*\\()',
        },
        { token: 'constant.numeric', regex: '\\b[0-9]+(?:\\.[0-9]+)?\\b' },
        { token: 'keyword.operator', regex: '[+*/%=!<>|&~^`-]+' },
        { token: 'paren', regex: '[(){}\\[\\]]' },
      ],
      comment: [
        { token: 'comment', regex: '\\*/', next: 'start' },
        { defaultToken: 'comment' },
      ],
    };
    this.normalizeRules();
  }
}

export const NtslCodeEditor = (props: Props) => {
  const { value, onChange, onCompile, onSave } = props;
  const container = useRef<HTMLDivElement>(null);
  const instance = useRef<ace.Ace.Editor | null>(null);
  const callbacks = useRef(props);
  callbacks.current = { value, onChange, onCompile, onSave };

  useEffect(() => {
    const editor = ace.edit(container.current!);
    instance.current = editor;
    const TextMode = ace.require('ace/mode/text').Mode;
    const mode = new TextMode();
    mode.HighlightRules = NtslHighlightRules;
    editor.session.setMode(mode);
    editor.setTheme('ace/theme/tomorrow_night');
    editor.setOptions({
      useWorker: false,
      showPrintMargin: false,
      fontSize: 14,
    });
    editor.session.setTabSize(4);
    editor.session.setUseSoftTabs(true);
    editor.setValue(callbacks.current.value, -1);
    editor.on('change', () => callbacks.current.onChange(editor.getValue()));
    editor.commands.addCommand({
      name: 'compileNtsl',
      bindKey: { win: 'Ctrl-Shift-B', mac: 'Command-Shift-B' },
      exec: () => callbacks.current.onCompile(editor.getValue()),
    });
    editor.commands.addCommand({
      name: 'saveNtslDraft',
      bindKey: { win: 'Ctrl-S', mac: 'Command-S' },
      exec: () => callbacks.current.onSave(editor.getValue()),
    });
    const observer = new ResizeObserver(() => editor.resize());
    observer.observe(container.current!);
    return () => {
      observer.disconnect();
      editor.destroy();
      instance.current = null;
    };
  }, []);

  useEffect(() => {
    if (instance.current && instance.current.getValue() !== value) {
      instance.current.setValue(value, -1);
    }
  }, [value]);

  return <div ref={container} style={{ width: '100%', height: '340px' }} />;
};

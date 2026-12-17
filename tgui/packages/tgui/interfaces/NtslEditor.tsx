import { useState } from 'react';
import { Button, Input, NoticeBox, Section, Stack } from 'tgui-core/components';

import { useBackend } from '../backend';
import { Window } from '../layouts';
import { NtslCodeEditor } from './NtslCodeEditor';

type Data = {
  network: string;
  status: string;
  servers: { id: string; ref: string }[];
  selected?: string;
  source?: string;
  enabled?: boolean;
  compiled?: boolean;
  error?: string;
  callback?: boolean;
  logs?: string[];
  draftKey?: string;
};

export const NtslEditor = () => {
  const { act, data } = useBackend<Data>();
  const [network, setNetwork] = useState(data.network);

  return (
    <Window width={800} height={650}>
      <Window.Content scrollable>
        <Section title="Telecommunications network">
          <Stack>
            <Stack.Item grow>
              <Input
                fluid
                maxLength={15}
                value={network}
                onChange={(_, value) => setNetwork(value)}
              />
            </Stack.Item>
            <Stack.Item>
              <Button onClick={() => act('network', { network })}>
                Scan network
              </Button>
            </Stack.Item>
          </Stack>
          {data.servers.map((server) => (
            <Button
              key={server.ref}
              selected={server.ref === data.selected}
              onClick={() => act('select', { ref: server.ref })}
            >
              {server.id}
            </Button>
          ))}
          {!data.servers.length && (
            <NoticeBox>No matching servers within 25 tiles.</NoticeBox>
          )}
        </Section>
        {data.selected && <Editor key={data.selected} />}
      </Window.Content>
    </Window>
  );
};

const Editor = () => {
  const { act, data } = useBackend<Data>();
  const ref = data.selected;
  const draftKey = data.draftKey || `ntsl-${ref}`;
  const [source, setSource] = useState(() => {
    try {
      const draft = sessionStorage.getItem(draftKey);
      if (draft !== null) return draft;
    } catch {
      // Private browser storage can be unavailable; editing still works.
    }
    return data.source || 'def process_signal(sig) {\n    return sig;\n}';
  });
  const [draftStatus, setDraftStatus] = useState('');
  const saveDraft = (current: string) => {
    setSource(current);
    try {
      sessionStorage.setItem(draftKey, current);
      setDraftStatus('Draft saved for this browser session.');
    } catch {
      setDraftStatus(
        'Draft could not be saved. Keep this editor open to retain it.',
      );
    }
  };
  const bytes = new TextEncoder().encode(source).length;
  const compile = (current: string) => {
    saveDraft(current);
    act('compile', { ref, source: current });
  };

  return (
    <Section title="Nanotrasen Scripting Language">
      <NoticeBox info>
        Return a signal from process_signal(sig), or null to block it. Globals
        persist between successful callbacks. Runtime errors disable execution
        and leave the original transmission and script state unchanged.
        Ctrl-Shift-B compiles the current draft; Ctrl-S saves a draft for this
        browser session.
      </NoticeBox>
      {!!data.error && <NoticeBox>{data.error}</NoticeBox>}
      <NtslCodeEditor
        value={source}
        onChange={setSource}
        onCompile={compile}
        onSave={saveDraft}
      />
      {!!draftStatus && <NoticeBox>{draftStatus}</NoticeBox>}
      <Stack mt={1}>
        <Stack.Item>
          <Button disabled={bytes > 16384} onClick={() => compile(source)}>
            Compile and upload
          </Button>
        </Stack.Item>
        <Stack.Item>
          <Button
            disabled={!data.compiled}
            selected={data.enabled}
            onClick={() => act('toggle', { ref })}
          >
            {data.enabled ? 'Disable execution' : 'Enable execution'}
          </Button>
        </Stack.Item>
        <Stack.Item>
          <Button onClick={() => saveDraft(source)}>Save draft</Button>
        </Stack.Item>
        <Stack.Item>
          <Button onClick={() => setSource(data.source || '')}>
            Load installed source
          </Button>
        </Stack.Item>
        <Stack.Item>
          <Button onClick={() => act('clear_memory', { ref })}>
            Clear memory
          </Button>
        </Stack.Item>
      </Stack>
      {bytes}/16384 bytes. Installed API:{' '}
      {data.callback ? 'Callback' : 'Legacy'}
      <Section title="NTSL reference" mt={1}>
        <p>
          Fields: sig.content, sig.source, sig.job, sig.freq, sig.pass,
          sig.filters, sig.say, sig.ask, sig.yell, sig.exclaim.
        </p>
        <p>
          Constants: channels.common, channels.engineering, filter_types.loud,
          filter_types.commanding.
        </p>
        <p>
          Lists: list(1, 2), list(&quot;key&quot; = value), values[1],
          values[&quot;key&quot;], .len, .Add(), .Copy(), .Cut(), .Find(),
          .Insert(), .Join(), .Remove(), .Swap().
        </p>
        <p>
          Output: broadcast(signal(&quot;Reply&quot;, channels.common)),
          remote_signal(frequency, code). State: mem(key), mem(key, value),
          mem(key, null), clearmem(). Legacy $content scripts also work.
        </p>
      </Section>
      {!!data.logs?.length && (
        <Section title="Console history">
          {data.logs.map((entry, index) => (
            <div key={index}>{entry}</div>
          ))}
        </Section>
      )}
    </Section>
  );
};

import { act } from 'react';
import { createRoot } from 'react-dom/client';

import { MarkdownRenderer } from './interfaces/MarkdownViewer';

jest.mock('./backend', () => ({ useBackend: () => ({ data: {} }) }));
jest.mock('./layouts', () => ({ Window: () => null }));

const render = (element: React.JSX.Element) => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  const container = document.createElement('div');
  act(() => createRoot(container).render(element));
  return container.innerHTML;
};

// Ported fix: tgstation#98575
describe('MarkdownRenderer', () => {
  it('removes unsafe HTML by default', () => {
    const html = render(
      <MarkdownRenderer content={'hi <img src="x" onerror="alert(1)">'} />,
    );
    expect(html).toContain('hi');
    expect(html).not.toContain('<img');
    expect(html).not.toContain('onerror');
  });

  it('still renders markdown', () => {
    const html = render(<MarkdownRenderer content="**bold**" />);
    expect(html).toContain('<strong>bold</strong>');
  });
});

export const DARK_XTERM_THEME = {
  background: '#0D0F17',
  foreground: '#E6EAF5',
  cursor: '#818CF8',
  cursorAccent: '#0D0F17',
  selectionBackground: 'rgba(129, 140, 248, 0.28)',
  black: '#1E2233',
  red: '#F87171',
  green: '#4ADE80',
  yellow: '#FBBF24',
  blue: '#60A5FA',
  magenta: '#C084FC',
  cyan: '#38BDF8',
  white: '#E6EAF5',
  brightBlack: '#64748B',
  brightRed: '#FCA5A5',
  brightGreen: '#86EFAC',
  brightYellow: '#FDE68A',
  brightBlue: '#93C5FD',
  brightMagenta: '#D8B4FE',
  brightCyan: '#7DD3FC',
  brightWhite: '#FFFFFF',
};

export const LIGHT_XTERM_THEME = {
  background: '#F7F8FC',
  foreground: '#171B26',
  cursor: '#4F46E5',
  cursorAccent: '#F7F8FC',
  selectionBackground: 'rgba(79, 70, 229, 0.16)',
  black: '#171B26',
  red: '#DC2626',
  green: '#15803D',
  yellow: '#B45309',
  blue: '#2563EB',
  magenta: '#7C3AED',
  cyan: '#0369A1',
  white: '#E2E8F0',
  brightBlack: '#64748B',
  brightRed: '#EF4444',
  brightGreen: '#16A34A',
  brightYellow: '#D97706',
  brightBlue: '#3B82F6',
  brightMagenta: '#9333EA',
  brightCyan: '#0284C7',
  brightWhite: '#0F172A',
};

export const TERMINAL_FONT =
  '"Cascadia Mono", "Cascadia Code", "JetBrains Mono", "Fira Code", "Sarasa Mono SC", "SF Mono", Menlo, Monaco, ui-monospace, Consolas, "Liberation Mono", monospace';

export function waitForTerminalFont(timeoutMs: number): Promise<void> {
  if (typeof document === 'undefined' || !document.fonts?.load) return Promise.resolve();
  return Promise.race([
    Promise.all([
      document.fonts.load('400 14px "Cascadia Mono"', 'Abc┌│└─╭╮╯╰⠋'),
      document.fonts.load('700 14px "Cascadia Mono"', 'Abc┌│└─'),
      document.fonts.load('400 14px "JetBrains Mono"', 'Abc'),
      document.fonts.load('700 14px "JetBrains Mono"', 'Abc'),
    ]).then(() => undefined),
    new Promise<void>((resolve) => window.setTimeout(resolve, timeoutMs)),
  ]).catch(() => undefined);
}

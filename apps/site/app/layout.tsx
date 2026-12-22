import type { Metadata, Viewport } from 'next';
import type { ReactNode } from 'react';
import './globals.css';

export const metadata: Metadata = {
  title: 'Apple Health for Claude and ChatGPT | inbeat',
  description:
    'Let the AI agent you already use read your Apple Health data and send workouts to your Apple Watch. Open source, on your own server if you like.',
  openGraph: {
    title: 'inbeat: your Apple Health, in the agent you already use',
    description: 'Your agent reads your Health data and sends workouts to your Apple Watch.',
  },
};
export const viewport: Viewport = { colorScheme: 'light dark' };

export default function Layout({ children }: { children: ReactNode }) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}

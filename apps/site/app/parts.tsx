export const SOURCE = 'https://github.com/tariqp/inbeat';

/** A picture that follows the reader's light or dark theme. */
export function Themed({ name, type, ...img }: { name: string; type: string; alt: string; width: number; height: number }) {
  return (
    <picture>
      <source media="(prefers-color-scheme: dark)" srcSet={`/img/${name}-dark.${type}`} />
      <img src={`/img/${name}-light.${type}`} {...img} />
    </picture>
  );
}

export function Footer() {
  return (
    <footer className="wrap">
      <p>inbeat is an independent project. Apple Health and Apple Watch are trademarks of Apple Inc. inbeat does not give medical advice.</p>
      <p><a href="/privacy" data-testid="footer_privacy">Privacy</a></p>
    </footer>
  );
}

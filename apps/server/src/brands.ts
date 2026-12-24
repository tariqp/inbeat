/** Where the agents the app has a logo for send the user back to. */
const HOSTS: Record<string, string> = {
  'claude.ai': 'claude',
  'claude.com': 'claude',
  'chatgpt.com': 'chatgpt',
  'chat.openai.com': 'chatgpt',
  'callback.mistral.ai': 'mistral',
  'www.perplexity.ai': 'perplexity',
  'enterprise.perplexity.ai': 'perplexity',
  'grok.com': 'grok',
  'console.x.ai': 'grok',
};

/** Goes by address, because anyone can call an agent Claude. Null if any address is somewhere else. */
export function brandOf(redirectUris: string[]) {
  const brands = new Set(redirectUris.map((uri) => {
    const url = URL.parse(uri);
    return (url?.protocol === 'https:' && HOSTS[url.hostname]) || null;
  }));
  return brands.size === 1 ? [...brands][0]! : null;
}

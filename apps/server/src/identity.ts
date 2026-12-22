import { createRemoteJWKSet, jwtVerify, type JWTVerifyGetKey } from 'jose';
import type { Config } from './config.ts';
import { sha256 } from './store.ts';

export type Provider = 'apple' | 'google';
export interface Identity {
  provider: Provider;
  subject: string;
  email?: string;
}

const PROVIDERS = {
  apple: {
    issuer: ['https://appleid.apple.com'],
    keys: 'https://appleid.apple.com/auth/keys',
    authorize: 'https://appleid.apple.com/auth/authorize',
  },
  google: {
    issuer: ['https://accounts.google.com', 'accounts.google.com'],
    keys: 'https://www.googleapis.com/oauth2/v3/certs',
    authorize: 'https://accounts.google.com/o/oauth2/v2/auth',
  },
};

export type Keys = Record<Provider, JWTVerifyGetKey>;
export const remoteKeys = (): Keys => ({
  apple: createRemoteJWKSet(new URL(PROVIDERS.apple.keys)),
  google: createRemoteJWKSet(new URL(PROVIDERS.google.keys)),
});

export const webClientId = (config: Config, provider: Provider) =>
  provider === 'apple' ? config.appleServiceId : config.googleClientId;

/**
 * The nonce contains this server's address, so a sign-in made for one server
 * is refused by every other one.
 */
export const nonceFor = (config: Config, challenge: string) => sha256(`${config.publicUrl}|${challenge}`);

/** Only an ID token is requested, which is why the server needs no client secret. */
export function signInUrl(config: Config, provider: Provider, state: string, challenge: string) {
  const url = new URL(PROVIDERS[provider].authorize);
  url.search = new URLSearchParams({
    client_id: webClientId(config, provider)!,
    redirect_uri: `${config.publicUrl}/login/callback/${provider}`,
    // Apple only returns an ID token together with a code; the code is ignored.
    response_type: provider === 'apple' ? 'code id_token' : 'id_token',
    response_mode: 'form_post',
    scope: provider === 'apple' ? 'email' : 'openid email',
    state,
    nonce: nonceFor(config, challenge),
  }).toString();
  return url.href;
}

export async function verifyIdentity(
  config: Config, keys: Keys, provider: Provider, audience: string, idToken: string, challenge: string,
): Promise<Identity> {
  const { payload } = await jwtVerify(idToken, keys[provider], {
    issuer: PROVIDERS[provider].issuer,
    audience,
    algorithms: ['RS256'],
    requiredClaims: ['sub', 'exp', 'nonce'],
  });
  if (payload.nonce !== nonceFor(config, challenge)) throw new Error('This sign-in was made for another server or session');
  return {
    provider,
    subject: payload.sub!,
    email: typeof payload.email === 'string' ? payload.email : undefined,
  };
}

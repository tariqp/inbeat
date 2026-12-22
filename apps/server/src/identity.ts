import { createRemoteJWKSet, jwtVerify, type JWTVerifyGetKey } from 'jose';
import type { Config } from './config.ts';
import { sha256 } from './store.ts';

const APPLE = 'https://appleid.apple.com';

export interface Identity {
  provider: 'apple';
  subject: string;
  /** A relay address if the user chose to hide theirs. */
  email?: string;
}

export const appleKeys = () => createRemoteJWKSet(new URL(`${APPLE}/auth/keys`));

/**
 * The nonce contains this server's address, so a sign-in made for one server
 * is refused by every other one.
 */
export const nonceFor = (config: Config, challenge: string) => sha256(`${config.publicUrl}|${challenge}`);

/** Only the ID token is used, which is why the server needs no client secret. */
export function signInUrl(config: Config, state: string, challenge: string) {
  const url = new URL(`${APPLE}/auth/authorize`);
  url.search = new URLSearchParams({
    client_id: config.appleServiceId!,
    redirect_uri: `${config.publicUrl}/login/callback/apple`,
    // Apple only returns an ID token together with a code; the code is ignored.
    response_type: 'code id_token',
    response_mode: 'form_post',
    scope: 'email',
    state,
    nonce: nonceFor(config, challenge),
  }).toString();
  return url.href;
}

export async function verifyIdentity(
  config: Config, keys: JWTVerifyGetKey, audience: string, idToken: string, challenge: string,
): Promise<Identity> {
  const { payload } = await jwtVerify(idToken, keys, {
    issuer: APPLE,
    audience,
    algorithms: ['RS256'],
    requiredClaims: ['sub', 'exp', 'nonce'],
  });
  if (payload.nonce !== nonceFor(config, challenge)) throw new Error('This sign-in was made for another server or session');
  return {
    provider: 'apple',
    subject: payload.sub!,
    email: typeof payload.email === 'string' ? payload.email : undefined,
  };
}

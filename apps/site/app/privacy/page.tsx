import type { Metadata } from 'next';
import { Footer, SOURCE, Themed } from '../parts';

export const metadata: Metadata = {
  title: 'Privacy | inbeat',
  description: 'What inbeat stores from Apple Health, who can see it, how long it is kept and how to delete it.',
};
const CONTACT = 'tarik.pelko@gmail.com';

export default function Privacy() {
  return (
    <>
      <header className="wrap top">
        <a href="/" data-testid="logo"><Themed name="logo" type="svg" alt="inbeat, home" width={126} height={22} /></a>
      </header>
      <main className="wrap text">
        <section>
          <h1>Privacy</h1>
          <p>Last changed on 22 December 2026.</p>
          <p>inbeat copies the Apple Health data you choose to a server, so that the AI agents you approve can read it. It does nothing else with it: no advertising, no selling, no profiling and no training of AI models.</p>

          <h2>Who is responsible</h2>
          <p>This page is about the iPhone app used with the hosted server at api.inbeat.app, and this website. Both are run by Tarik Pelko, reachable at <a href={`mailto:${CONTACT}`} data-testid="privacy_contact">{CONTACT}</a>.</p>
          <p>inbeat is open source, and you can use the app with another server. Whoever runs that server is then responsible for your data, and we never receive it.</p>

          <h2>What is stored</h2>
          <ul>
            <li><strong>Your account.</strong> The identifier Apple gives us for you, and your email address. If you choose Hide My Email, we only get a relay address from Apple.</li>
            <li><strong>The Health data you switch on.</strong> Workouts, sleep, heart rate, resting heart rate, heart rate variability, heart rate recovery, respiratory rate, wrist temperature, blood oxygen, VO₂ max, steps, distance, flights climbed, active energy, exercise time, time in daylight, weight and body fat. A workout includes its sport, times, distance, energy, heart rate, how hard it felt, the name of the app or device that recorded it and, for runs, pace, power and cadence. Routes and locations are not read.</li>
            <li><strong>Your time zone,</strong> so days and nights are counted correctly.</li>
            <li><strong>Your agents.</strong> The name of each agent you approve, what it may do, and what it last did and when.</li>
            <li><strong>Workouts agents send you,</strong> until they are removed.</li>
            <li><strong>Your consent.</strong> What you chose to share, which agents you approved or removed, when, and the words you were shown. We keep this to be able to prove that you agreed, until you delete your account.</li>
          </ul>
          <p>The questions you write for reports stay on your phone until you open them in your agent.</p>

          <h2>Why we may use it</h2>
          <p>Health data is sensitive, so we use it only with your consent. You give it by choosing what to share in the app and by approving each agent. You can take it back at any time by turning a kind of data off, removing an agent or deleting your account.</p>

          <h2>Who can see it</h2>
          <ul>
            <li><strong>Agents you approve.</strong> What an agent reads goes to the company behind it, such as Anthropic for Claude or OpenAI for ChatGPT, and their privacy terms apply from there. Removing the agent in inbeat stops new access. It does not delete what the agent has already read.</li>
            <li><strong>The person who runs the server.</strong> The data is not encrypted inside the database, so the operator could technically read it. We look only when that is needed to fix a problem or the law requires it.</li>
            <li><strong>Companies that carry it for us.</strong> DigitalOcean hosts the server, in Frankfurt, Germany. Cloudflare passes on the traffic between you, your agent and the server, and can technically see it on the way.</li>
          </ul>
          <p>We share it with nobody else.</p>

          <h2>How long it is kept</h2>
          <ul>
            <li>Detailed heart rate is deleted after 90 days.</li>
            <li>Everything else stays until you turn it off or delete your account. Turning a kind of data off deletes it from the server.</li>
            <li>Daily backups are kept for about two weeks, so deleted data disappears from them by then.</li>
          </ul>
          <p>Your data in Apple Health is never changed or deleted by inbeat.</p>

          <h2>Your rights</h2>
          <p>In the app, <strong>Settings › Delete account and data</strong> deletes everything at once. You can also write to us to get a copy of your data, correct it, or ask anything about it. If you think we handle it wrongly, you can complain to the data protection authority where you live.</p>
          <p>inbeat is not meant for anyone under 16.</p>

          <h2>This website</h2>
          <p>It has no analytics and sets no cookies of its own. Cloudflare delivers it and processes your IP address to do so. The page where you approve an agent uses one cookie, for at most an hour, to keep that sign-in tied to your browser.</p>

          <h2>Changes</h2>
          <p>If this page changes, the date at the top does too, and every earlier version stays visible in the <a href={SOURCE} data-testid="privacy_source">source</a>.</p>
        </section>
      </main>
      <Footer />
    </>
  );
}

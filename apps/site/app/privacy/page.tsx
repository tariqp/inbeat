import type { Metadata } from 'next';
import { Footer, SOURCE, Themed } from '../parts';

export const metadata: Metadata = {
  title: 'Privacy | inbeat',
  description: 'Where your Apple Health data goes when you use inbeat, who can see it and how to delete it.',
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
          <p>Last changed on 24 December 2026.</p>
          <p>The inbeat app sends the Apple Health data you choose to one place: the server whose address you enter. We do not run a server for the public, so we do not receive your Health data. There is no advertising, no analytics, no selling and no training of AI models.</p>

          <h2>Who is responsible</h2>
          <p>The person who runs the server you choose is responsible for the data on it. If that is you, it stays in your hands. If it is someone else, ask them how they look after it: they can read what is stored there.</p>
          <p>The app and this website are made by Tarik Pelko, reachable at <a href={`mailto:${CONTACT}`} data-testid="privacy_contact">{CONTACT}</a>. inbeat is open source.</p>

          <h2>What the app sends to your server</h2>
          <ul>
            <li><strong>The Health data you switch on.</strong> Workouts, sleep, heart rate, resting heart rate, heart rate variability, heart rate recovery, respiratory rate, wrist temperature, blood oxygen, VO₂ max, steps, distance, flights climbed, active energy, exercise time, time in daylight, weight and body fat. A workout includes its sport, times, distance, energy, heart rate, how hard it felt, the name of the app or device that recorded it and, for runs, pace, power and cadence. Routes and locations are not read.</li>
            <li><strong>Your sign-in.</strong> Only the name your sign-in code was made for.</li>
            <li><strong>Your time zone,</strong> so days and nights are counted correctly.</li>
            <li><strong>Your consent.</strong> What you chose to share, when, and the words you were shown.</li>
          </ul>
          <p>The server also keeps the name of each agent you approve, what it may do and what it last did, and the workouts agents send you. The questions you write for reports stay on your phone until you open them in your agent.</p>

          <h2>Agents you approve</h2>
          <p>What an agent reads goes to the company behind it, such as Anthropic for Claude, OpenAI for ChatGPT, Mistral AI for Vibe or xAI for Grok, and their privacy terms apply from there. Removing the agent in inbeat stops new access. It does not delete what the agent has already read.</p>

          <h2>Taking it back</h2>
          <ul>
            <li>Nothing is sent until you turn it on. Turning a kind of data off deletes it from the server.</li>
            <li>Removing an agent ends its access at once.</li>
            <li>In the app, <strong>Settings › Delete account and data</strong> deletes everything on the server. Backups are up to the person who runs it.</li>
            <li>Detailed heart rate is deleted after 90 days, unless the server is set up differently.</li>
          </ul>
          <p>Your data in Apple Health is never changed or deleted by inbeat.</p>
          <p>inbeat is not meant for anyone under 16.</p>

          <h2>Our test server</h2>
          <p>We run api.inbeat.app for ourselves and a few invited testers. If you use it, we are responsible for your data there, and use it only with your consent, to make inbeat work for you. DigitalOcean hosts it in Frankfurt, Germany, and Cloudflare passes on the traffic and can technically see it on the way. The data is not encrypted inside the database; we look at it only when that is needed to fix a problem or the law requires it. Accounts made there with Apple, in earlier versions, also hold the identifier and email address Apple gave. Daily backups are kept for about two weeks. Write to us for a copy or a correction, and if you think we handle your data wrongly, you can complain to the data protection authority where you live.</p>

          <h2>This website</h2>
          <p>It has no analytics and sets no cookies of its own. Cloudflare delivers it and processes your IP address to do so. On a server, the page where you approve an agent uses one cookie, for at most an hour, to keep that sign-in tied to your browser.</p>

          <h2>Changes</h2>
          <p>If this page changes, the date at the top does too, and every earlier version stays visible in the <a href={SOURCE} data-testid="privacy_source">source</a>.</p>
        </section>
      </main>
      <Footer />
    </>
  );
}

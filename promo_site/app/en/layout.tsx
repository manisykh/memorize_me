import SiteDocument from "./_generated/app/site-document";
export { metadata, viewport } from "./_generated/app/site-document";
export default function EnglishLayout({ children }: { children: React.ReactNode }) {
  return <SiteDocument locale="en">{children}</SiteDocument>;
}

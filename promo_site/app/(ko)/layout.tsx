import SiteDocument from "../site-document";
export { metadata, viewport } from "../site-document";
export default function KoreanLayout({ children }: { children: React.ReactNode }) {
  return <SiteDocument locale="ko">{children}</SiteDocument>;
}

import type { Metadata, Viewport } from "next";
import { siteUrl } from "../lib/site-seo";
import { LanguagePreference } from "./language-switcher";
import "./languages.css";
import "./globals.css";
import "./manual.css";
import "./feedback.css";
import "./product-media.css";

const title = "Memorize Me | 시트에서 시작하는 단어 학습";
const description =
  "Google 시트를 플래시카드, 퀴즈, 맞춤 복습과 AI 시험지로 이어주는 단어 학습 앱 Memorize Me.";

const metadataBase = new URL(siteUrl);
const socialImage = new URL("/og-20261108.png", metadataBase).toString();

export const metadata: Metadata = {
  metadataBase,
  title,
  description,
  // 소유 확인 코드는 공개 메타태그이며 발급받은 content 값만 설정합니다.
  verification: {
    google: process.env.GOOGLE_SITE_VERIFICATION?.trim() || undefined,
    other: process.env.NAVER_SITE_VERIFICATION?.trim()
      ? { "naver-site-verification": process.env.NAVER_SITE_VERIFICATION.trim() }
      : undefined,
  },
  keywords: [
    "엑셀 단어장 앱",
    "구글 시트 단어 암기",
    "영어 단어장 앱",
    "플래시카드 학습",
    "스펠링 퀴즈",
    "단어 복습 앱",
  ],
  openGraph: {
    title,
    description,
    type: "website",
    locale: "ko_KR",
    images: [{ url: socialImage, width: 1792, height: 896, alt: "Memorize Me" }],
  },
  twitter: {
    card: "summary_large_image",
    title,
    description,
    images: [socialImage],
  },
  icons: {
    icon: "/app-icon-192.png",
    apple: "/app-icon-192.png",
  },
};

export const viewport: Viewport = {
  width: "device-width",
  initialScale: 1,
  themeColor: "#ffffff",
};

export default function RootLayout({
  children,
  locale = "ko",
}: Readonly<{
  children: React.ReactNode;
  locale?: "ko" | "en";
}>) {
  return (
    <html lang={locale}>
      <head>
        <link rel="preload" as="image" href="/media/hero/wordbook-hero-bg-v1.webp" type="image/webp" media="(min-width: 621px)" fetchPriority="high" />
        <link rel="preload" as="image" href="/media/hero/wordbook-hero-bg-mobile-v1.webp" type="image/webp" media="(max-width: 620px)" fetchPriority="high" />
      </head>
      <body><LanguagePreference />{children}</body>
    </html>
  );
}

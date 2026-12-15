"use client";

import { usePathname } from "next/navigation";
import { useEffect } from "react";

function rememberLanguage(locale: "ko" | "en") {
  try { localStorage.setItem("memorize-me-language", locale); }
  catch { /* 저장이 차단돼도 URL로 언어를 선택할 수 있습니다. */ }
}

export function LanguagePreference() {
  const pathname = usePathname();
  useEffect(() => {
    // /en/ 직접 접근은 우선하고, 홈을 다시 방문할 때만 이전 선택을 복원합니다.
    try {
      if (pathname === "/" && localStorage.getItem("memorize-me-language") === "en") {
        location.replace(`/en/${location.search}${location.hash}`);
      }
    } catch { /* 저장소를 차단한 브라우저에서도 언어 링크는 작동합니다. */ }
  }, [pathname]);
  return null;
}

export function LanguageSwitcher() {
  const pathname = usePathname() || "/";
  const english = pathname === "/en" || pathname.startsWith("/en/");
  const koreanPath = english ? pathname.replace(/^\/en(?=\/|$)/, "") || "/" : pathname;
  return <span className="language-switcher" role="group" aria-label={english ? "Language" : "언어 선택"}>
    <a href={koreanPath} lang="ko" hrefLang="ko" aria-current={!english ? "page" : undefined} onClick={() => rememberLanguage("ko")}>한국어</a>
    <a href={`/en${koreanPath === "/" ? "/" : koreanPath}`} lang="en" hrefLang="en" aria-current={english ? "page" : undefined} onClick={() => rememberLanguage("en")}>English</a>
  </span>;
}

// 미리보기 배포 주소가 검색 대표 주소로 등록되지 않도록 공개 주소를 우선합니다.
export const siteUrl = new URL(
  process.env.NEXT_PUBLIC_SITE_URL?.trim() ||
    process.env.URL?.trim() ||
    "https://memorizeme-app.netlify.app",
).origin;

export function publicPageUrl(path: string) {
  const pathname = path === "/" || path.includes(".") ? path : `${path.replace(/\/$/, "")}/`;
  return new URL(pathname, `${siteUrl}/`).toString();
}

import type { MetadataRoute } from "next";
import { siteUrl } from "../lib/site-seo";
export const dynamic = "force-static";
export default function robots(): MetadataRoute.Robots {
  // 관리 화면의 noindex를 검색로봇이 읽을 수 있도록 API 순회만 제외합니다.
  return { rules: { userAgent: "*", allow: "/", disallow: "/api/" }, sitemap: `${siteUrl}/sitemap.xml` };
}

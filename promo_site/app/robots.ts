import type { MetadataRoute } from "next";
import { publicPageUrl } from "../lib/site-seo";

export const dynamic = "force-static";

export default function robots(): MetadataRoute.Robots {
  // 관리 화면의 기존 noindex를 읽을 수 있도록 두고 API 순회만 제외합니다.
  return {
    rules: { userAgent: "*", allow: "/", disallow: "/api/" },
    sitemap: publicPageUrl("/sitemap.xml"),
  };
}

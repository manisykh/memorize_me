import type { MetadataRoute } from "next";
import { publicPageUrl } from "../lib/site-seo";

export const dynamic = "force-static";

export default function sitemap(): MetadataRoute.Sitemap {
  // 관리자·제작용 화면은 공개 검색 목록에 포함하지 않습니다.
  return ["/", "/ai-api", "/testing", "/feedback", "/manual", "/privacy", "/account-deletion"].map(
    (path) => ({ url: publicPageUrl(path) }),
  );
}

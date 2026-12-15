import type { MetadataRoute } from "next";
import { publicPaths, siteUrl } from "../lib/site-seo";
export const dynamic = "force-static";
export default function sitemap(): MetadataRoute.Sitemap {
  return publicPaths.flatMap((path) => ["", "/en"].map((prefix) => ({
    url: `${siteUrl}${prefix}${path}`,
    alternates: { languages: { ko: `${siteUrl}${path}`, en: `${siteUrl}/en${path}` } },
  })));
}

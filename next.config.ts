import type { NextConfig } from "next";

const privateHeaders = [
  { key: "Cache-Control", value: "no-store" },
  { key: "Referrer-Policy", value: "no-referrer" },
];

const founderPortraitFiles = ["./assets/founder-portraits/founder-*.{webp,png,jpg,jpeg}"];

const config: NextConfig = {
  agentRules: false,
  experimental: { agentUpgrade: false },
  poweredByHeader: false,
  outputFileTracingIncludes: {
    "/about": founderPortraitFiles,
    "/api/v1/public/about": founderPortraitFiles,
    "/api/v1/public/about/photo": founderPortraitFiles,
  },
  async headers() {
    return [
      {
        source: "/:path*",
        headers: [
          { key: "X-Content-Type-Options", value: "nosniff" },
          { key: "X-Frame-Options", value: "DENY" },
          { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" },
          ...(process.env.TC_ENV === "production" ? [] : [
            { key: "X-Robots-Tag", value: "noindex, nofollow" },
          ]),
        ],
      },
      ...["/student/:path*", "/admin/:path*", "/sign-in", "/setup", "/recover/:path*", "/review/submit", "/api/v1/:path*"].map((source) => ({
        source,
        headers: privateHeaders,
      })),
      {
        source: "/student",
        headers: [{ key: "Referrer-Policy", value: "same-origin" }],
      },
    ];
  },
};

export default config;

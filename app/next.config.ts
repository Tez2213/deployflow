import type { NextConfig } from "next";

// Static export: `next build` writes plain HTML/CSS/JS into ./out
// which CodeBuild later syncs to the S3 bucket of each environment.
const nextConfig: NextConfig = {
  output: "export",
  trailingSlash: true, // /dashboard -> /dashboard/index.html (works on S3 + CloudFront)
  images: { unoptimized: true }, // no image server on S3
};

export default nextConfig;

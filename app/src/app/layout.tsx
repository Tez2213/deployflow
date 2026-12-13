import type { Metadata } from "next";
import { Geist, Geist_Mono } from "next/font/google";
import "./globals.css";
import { EnvProvider } from "@/components/EnvContext";
import { EnvBar } from "@/components/EnvBar";
import { Nav } from "@/components/Nav";

const geistSans = Geist({ variable: "--font-geist-sans", subsets: ["latin"] });
const geistMono = Geist_Mono({ variable: "--font-geist-mono", subsets: ["latin"] });

export const metadata: Metadata = {
  title: "DeployFlow — Multi-Environment CI/CD on AWS",
  description:
    "Automated CI/CD for a static Next.js site: GitHub Actions → S3 (+ CloudFront) across dev, staging and prod, provisioned with Terraform.",
};

export default function RootLayout({ children }: LayoutProps<"/">) {
  return (
    <html lang="en" className={`${geistSans.variable} ${geistMono.variable}`}>
      <body>
        <EnvProvider>
          <EnvBar />
          <Nav />
          {children}
          <footer className="footer">
            <div className="wrap">
              <span>DeployFlow · IT317E DevOps Engineering · End-Semester Project</span>
              <span>Next.js · GitHub Actions · S3 · CloudFront · Lambda · Terraform</span>
            </div>
          </footer>
        </EnvProvider>
      </body>
    </html>
  );
}

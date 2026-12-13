import type { Metadata } from "next";
import { Dashboard } from "@/components/Dashboard";

export const metadata: Metadata = { title: "Live Dashboard · DeployFlow" };

export default function DashboardPage() {
  return (
    <main className="wrap">
      <Dashboard />
    </main>
  );
}

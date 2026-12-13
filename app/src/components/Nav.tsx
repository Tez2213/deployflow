"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";

export function Nav() {
  const path = usePathname();
  const is = (p: string) => (path === p || path === p + "/" ? "active" : "");
  return (
    <nav className="nav">
      <div className="wrap">
        <Link href="/" className="brand">
          <span className="logo">D</span> DeployFlow
        </Link>
        <div className="navlinks">
          <Link href="/" className={is("/")}>Overview</Link>
          <Link href="/dashboard/" className={is("/dashboard")}>Live Dashboard</Link>
        </div>
      </div>
    </nav>
  );
}

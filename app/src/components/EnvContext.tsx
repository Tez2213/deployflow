"use client";

import { createContext, useContext, useEffect, useState } from "react";
import { loadRuntimeEnv } from "@/lib/runtime";
import type { RuntimeEnv } from "@/lib/types";

const Ctx = createContext<RuntimeEnv | null>(null);

export function EnvProvider({ children }: { children: React.ReactNode }) {
  const [env, setEnv] = useState<RuntimeEnv | null>(null);
  useEffect(() => {
    loadRuntimeEnv().then(setEnv);
  }, []);
  return <Ctx.Provider value={env}>{children}</Ctx.Provider>;
}

export const useRuntimeEnv = () => useContext(Ctx);

// Shape of the JSON returned by the DeployFlow API (Lambda behind API Gateway).
// Keep in sync with lambda/api/index.mjs.

export type RuntimeEnv = {
  environment: string;
  releaseId: string;
  commitId: string;
  commitMessage: string;
  buildId: string;
  deployedAt: string | null;
  apiUrl: string;
};

export type Point = { t: string; v: number };

export type Stage = {
  name: string;
  url?: string;
  status: string | null;
  lastChanged: string | null;
  actions: { name: string; status: string | null; summary: string | null }[];
};

export type Execution = {
  id: string;
  status: string;
  trigger: string | null;
  startTime: string | null;
  lastUpdateTime: string | null;
  durationSec: number | null;
  commitId: string | null;
  commitMessage: string | null;
  commitUrl: string | null;
  runUrl?: string;
  runNumber?: number;
};

export type Build = {
  id: string;
  project: string;
  status: string;
  phase: string | null;
  startTime: string | null;
  endTime: string | null;
  durationSec: number | null;
  commitId: string | null;
  logsUrl: string | null;
};

export type Deployment = {
  env: string;
  deployedAt: string;
  releaseId: string;
  commitId: string;
  commitMessage: string;
  status: string;
  type: string;
  durationSec: number | null;
  buildId: string | null;
};

export type EnvHealth = {
  env: string;
  url: string;
  up: boolean;
  statusCode: number | null;
  latencyMs: number | null;
  release: { releaseId: string; commitId: string; deployedAt: string | null } | null;
};

export type DashboardData = {
  generatedAt: string;
  pipeline: {
    name: string;
    consoleUrl: string;
    latestRun: { number: number; url: string } | null;
    stages: Stage[];
    executions: Execution[];
  };
  builds: Build[];
  deployments: Deployment[];
  environments: EnvHealth[];
  metrics: {
    availability: Record<string, Point[]>;
    latency: Record<string, Point[]>;
    requests: Record<string, Point[]>;
    probes: Record<string, number>;
  };
  repoUrl: string;
  cdn: string;
  errors: string[];
};

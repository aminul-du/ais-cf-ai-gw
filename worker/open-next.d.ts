declare module "../.open-next/worker.js" {
  const mod: {
    default?: {
      fetch: (request: Request, env: unknown, ctx: unknown) => Promise<Response> | Response;
    };
  };
  export default mod;
}

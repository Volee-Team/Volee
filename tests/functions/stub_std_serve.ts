// Test stand-in for std@0.177.0/http/server.ts: hands the handler to the
// harness instead of opening a port. See harness.ts.
type Handler = (req: Request) => Response | Promise<Response>;
export function serve(handler: Handler): Promise<void> {
  (globalThis as { __capturedHandler?: Handler }).__capturedHandler = handler;
  return Promise.resolve();
}

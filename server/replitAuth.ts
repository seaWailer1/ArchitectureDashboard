import type { Express, RequestHandler } from 'express';

export async function setupAuth(app: Express) {
  // Minimal dev auth setup: use a simple session-like placeholder
  // For real deployments, replace with proper Replit/OpenID auth
  app.use((req: any, _res, next) => {
    // In development, allow anonymous or preset dev user behavior elsewhere
    req.user = req.user || null;
    next();
  });
}

export const isAuthenticated: RequestHandler = (req: any, res, next) => {
  if (process.env.NODE_ENV === 'development') {
    return next();
  }

  if (!req.user) {
    res.status(401).json({ message: 'Unauthorized' });
    return;
  }

  next();
};

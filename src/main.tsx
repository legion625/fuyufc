import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import App from './App.tsx';
import EnvBanner from './components/EnvBanner';
import { ThemeProvider } from './lib/theme';
import './index.css';

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <ThemeProvider>
      <EnvBanner />
      <App />
    </ThemeProvider>
  </StrictMode>
);

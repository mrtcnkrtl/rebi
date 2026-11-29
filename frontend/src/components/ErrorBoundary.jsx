import { Component } from "react";
import SorryState from "./SorryState";

export default class ErrorBoundary extends Component {
  constructor(props) {
    super(props);
    this.state = { hasError: false, error: null, errorInfo: null };
  }

  static getDerivedStateFromError(error) {
    return { hasError: true, error };
  }

  componentDidCatch(error, errorInfo) {
    console.error("React Error Boundary:", error, errorInfo);
    this.setState({ errorInfo });
  }

  render() {
    if (this.state.hasError) {
      const isDev = import.meta.env.DEV;
      return (
        <div className="min-h-screen flex items-center justify-center bg-teal-50 px-4">
          <div className="w-full max-w-md">
            <SorryState
              variant="page"
              onRetry={() => {
                this.setState({ hasError: false, error: null, errorInfo: null });
              }}
              secondary={() => {
                window.location.href = "/";
              }}
            />
            {isDev && this.state.error && (
              <div className="mt-3 text-left bg-red-50 rounded-xl p-3 max-h-40 overflow-auto">
                <p className="text-xs font-mono text-red-700 break-words">{this.state.error.toString()}</p>
                {this.state.errorInfo?.componentStack && (
                  <p className="text-[10px] font-mono text-red-500 mt-2 break-words whitespace-pre-wrap">
                    {this.state.errorInfo.componentStack.slice(0, 500)}
                  </p>
                )}
              </div>
            )}
          </div>
        </div>
      );
    }
    return this.props.children;
  }
}

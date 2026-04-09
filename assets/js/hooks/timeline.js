import { useEffect, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import { ThemeProvider, createTheme } from "@mui/material/styles";
import Box from "@mui/material/Box";
import Typography from "@mui/material/Typography";
import Chip from "@mui/material/Chip";
import MuiTimeline from "@mui/lab/Timeline";
import TimelineItem, { timelineItemClasses } from "@mui/lab/TimelineItem";
import TimelineSeparator from "@mui/lab/TimelineSeparator";
import TimelineConnector from "@mui/lab/TimelineConnector";
import TimelineContent from "@mui/lab/TimelineContent";
import TimelineDot from "@mui/lab/TimelineDot";

// Themes
// Two pre-built MUI themes, one per color scheme.  Created once at module load
// so they are never re-instantiated on re-renders.

const lightTheme = createTheme({
  palette: {
    mode: "light",
    primary: { main: "#1b3a5c" },
    success: { main: "#198754" },
    warning: { main: "#ffc107" },
    error:   { main: "#dc3545" },
    info:    { main: "#0dcaf0" },
  },
  typography: {
    fontFamily: '-apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif',
    fontSize: 14,
  },
  components: {
    MuiChip: { styleOverrides: { root: { borderRadius: 4 } } },
  },
});

const darkTheme = createTheme({
  palette: {
    mode: "dark",
    primary: { main: "#3d5a7f" },
    success: { main: "#4ade80" },
    warning: { main: "#fbbf24" },
    error:   { main: "#f87171" },
    info:    { main: "#22d3ee" },
  },
  typography: {
    fontFamily: '-apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif',
    fontSize: 14,
  },
  components: {
    MuiChip: { styleOverrides: { root: { borderRadius: 4 } } },
  },
});

// AppThemeProvider
// Picks light or dark theme based on the OS color-scheme preference and updates
// automatically if the user switches while the page is open.

function AppThemeProvider({ children }) {
  const [isDark, setIsDark] = useState(
    () => window.matchMedia("(prefers-color-scheme: dark)").matches
  );

  useEffect(() => {
    const mq = window.matchMedia("(prefers-color-scheme: dark)");
    const handler = (e) => setIsDark(e.matches);
    mq.addEventListener("change", handler);
    return () => mq.removeEventListener("change", handler);
  }, []);

  return (
    <ThemeProvider theme={isDark ? darkTheme : lightTheme}>
      {children}
    </ThemeProvider>
  );
}

// Timeline
// Merges provisioning transitions and script-progress events into a single
// chronological list and renders them with MUI Lab's Timeline component.
//
//   Transitions   -> primary dot: "from -> to", optional FORCED chip + timing
//   Script events -> success dot: "Script: <stage> == <detail>"

function TimelineComponent({ transitions, events }) {
  const bottomRef = useRef(null);

  useEffect(() => {
    if (bottomRef.current) {
      bottomRef.current.scrollIntoView({ behavior: "smooth" });
    }
  }, [transitions, events]);

  const items = [];

  (transitions || []).forEach((t) => {
    items.push({
      type: "transition",
      time: t.at,
      from: t.from,
      to: t.to,
      held_for_ms: t.held_for_ms,
      attempts: t.attempts_at_stage,
      forced: t.forced || false,
    });
  });

  (events || []).forEach((e) => {
    if (e.subsystem === "script") {
      items.push({
        type: "script_progress",
        time: e.timestamp || e.received_at,
        stage: e.event,
        detail: e.detail,
      });
    }
  });

  items.sort((a, b) => (a.time || "").localeCompare(b.time || ""));

  if (items.length === 0) {
    return (
      <Typography
        variant="body2"
        color="text.secondary"
        sx={{ fontStyle: "italic", py: 2, px: 1 }}
      >
        No events yet. Waiting for provisioning activity...
      </Typography>
    );
  }

  return (
    <MuiTimeline
      sx={{
        // Remove the empty left gutter that MUI adds for the opposite-content
        // slot ... we keep the dot + connector on the left and content on the right.
        [`& .${timelineItemClasses.root}:before`]: { flex: 0, padding: 0 },
        p: 0,
        m: 0,
      }}
    >
      {items.map((item, idx) => (
        <TimelineItem key={idx}>
          <TimelineSeparator>
            <TimelineDot
              color={item.type === "transition" ? "primary" : "success"}
              sx={{ my: 0.5, width: 10, height: 10, boxShadow: "none" }}
            />
            {idx < items.length - 1 && (
              <TimelineConnector sx={{ minHeight: 16 }} />
            )}
          </TimelineSeparator>

          <TimelineContent sx={{ py: 0.5, px: 1.5, pb: 1 }}>
            {item.type === "transition" ? (
              <Box>
                <Box sx={{ display: "flex", alignItems: "center", gap: 0.75, flexWrap: "wrap" }}>
                  <Typography variant="body2" fontWeight={600} component="span">
                    {item.from} {"->"} {item.to}
                  </Typography>
                  {item.forced && (
                    <Chip
                      label="FORCED"
                      size="small"
                      color="warning"
                      sx={{ height: 18, fontSize: "0.6rem", fontWeight: 700 }}
                    />
                  )}
                </Box>
                {item.held_for_ms != null && (
                  <Typography variant="caption" color="text.secondary" sx={{ display: "block" }}>
                    held {item.held_for_ms}ms &middot; {item.attempts} attempt{item.attempts !== 1 ? "s" : ""}
                  </Typography>
                )}
                <Typography variant="caption" color="text.disabled" sx={{ display: "block" }}>
                  {item.time ? new Date(item.time).toLocaleTimeString() : ""}
                </Typography>
              </Box>
            ) : (
              <Box>
                <Box sx={{ display: "flex", alignItems: "baseline", gap: 0.5, flexWrap: "wrap" }}>
                  <Typography variant="body2" fontWeight={600} color="success.main" component="span">
                    Script: {item.stage}
                  </Typography>
                  {item.detail && (
                    <Typography variant="caption" color="text.secondary" component="span">
                      == {item.detail}
                    </Typography>
                  )}
                </Box>
                <Typography variant="caption" color="text.disabled" sx={{ display: "block" }}>
                  {item.time ? new Date(item.time).toLocaleTimeString() : ""}
                </Typography>
              </Box>
            )}
          </TimelineContent>
        </TimelineItem>
      ))}

      <div ref={bottomRef} />
    </MuiTimeline>
  );
}

// ── Pipeline ──────────────────────────────────────────────────────────────────
// Renders the ordered provisioning stages as a horizontal row of MUI Chips,
// each coloured to reflect its status relative to the active stage:
//
//   complete -> filled success  (green)
//   current  -> filled primary  (navy)
//   held     -> filled warning  (amber)   -- active but awaiting gate release
//   future   -> outlined default (grey)

function PipelineComponent({ stages, currentStage, gateStatus }) {
  const stageList  = stages || [];
  const currentIdx = stageList.indexOf(currentStage);

  return (
    <Box sx={{ display: "flex", flexWrap: "wrap", gap: 0.5, py: 1 }}>
      {stageList.map((stage, idx) => {
        let color   = "default";
        let variant = "outlined";

        if (idx < currentIdx) {
          color = "success"; variant = "filled";
        } else if (idx === currentIdx) {
          color   = gateStatus?.gate === "held" ? "warning" : "primary";
          variant = "filled";
        }

        return (
          <Chip
            key={stage}
            label={stage.replace(/_/g, " ")}
            color={color}
            variant={variant}
            size="small"
            sx={{ fontSize: "0.7rem", height: 24 }}
          />
        );
      })}
    </Box>
  );
}

function macFromId(el, prefix) {
  return el.id.replace(`${prefix}-`, "");
}

// LiveView Hook: Timeline

const TimelineHook = {
  mounted() {
    const initial = JSON.parse(this.el.dataset.transitions || "[]");
    const events  = JSON.parse(this.el.dataset.events      || "[]");

    this._root = createRoot(this.el);
    this._root.render(
      <AppThemeProvider>
        <TimelineComponent transitions={initial} events={events} />
      </AppThemeProvider>
    );

    const mac = macFromId(this.el, "timeline");
    this.handleEvent(`timeline-update-${mac}`, (data) => {
      this._root.render(
        <AppThemeProvider>
          <TimelineComponent
            transitions={data.transitions || []}
            events={data.events || []}
          />
        </AppThemeProvider>
      );
    });
  },

  destroyed() {
    if (this._root) this._root.unmount();
  },
};

// LiveView Hook: Pipeline

const PipelineHook = {
  mounted() {
    const stages  = JSON.parse(this.el.dataset.stages || "[]");
    const current = this.el.dataset.current || "";
    const gate    = JSON.parse(this.el.dataset.gate   || "null");

    this._root = createRoot(this.el);
    this._root.render(
      <AppThemeProvider>
        <PipelineComponent
          stages={stages}
          currentStage={current}
          gateStatus={gate}
        />
      </AppThemeProvider>
    );

    const mac = macFromId(this.el, "pipeline");
    this.handleEvent(`pipeline-update-${mac}`, (data) => {
      this._root.render(
        <AppThemeProvider>
          <PipelineComponent
            stages={data.stages || []}
            currentStage={data.current || ""}
            gateStatus={data.gate || null}
          />
        </AppThemeProvider>
      );
    });
  },

  destroyed() {
    if (this._root) this._root.unmount();
  },
};

export { TimelineHook, PipelineHook };

import {
    KeyboardEvent,
    ReactNode,
    useEffect,
    useId,
    useRef,
    useState,
} from "react";

import classes from "./Panels.module.css";

export type PanelTab = {
    id?: string;
    label: ReactNode;
    content: ReactNode;
    /** Called after the tab becomes active, e.g. to scroll its content. */
    onSelect?: () => void;
};

type PanelsProps = {
    tabs: PanelTab[];
    defaultActiveIndex?: number;
    className?: string;
};

const Panels = ({ tabs, defaultActiveIndex = 0, className }: PanelsProps) => {
    const baseId = useId();
    const [activeIndex, setActiveIndex] = useState(defaultActiveIndex);
    const [pendingSelect, setPendingSelect] = useState<number | null>(null);
    const tabRefs = useRef<Array<HTMLButtonElement | null>>([]);

    const currentIndex =
        tabs.length === 0 ? -1 : Math.min(activeIndex, tabs.length - 1);

    useEffect(() => {
        if (tabs.length > 0 && activeIndex >= tabs.length) {
            setActiveIndex(tabs.length - 1);
        }
    }, [tabs.length, activeIndex]);

    useEffect(() => {
        if (pendingSelect === null) return;
        tabs[pendingSelect]?.onSelect?.();
        setPendingSelect(null);
    }, [pendingSelect, tabs]);

    const selectTab = (index: number) => {
        setActiveIndex(index);
        setPendingSelect(index);
    };

    const onKeyDown = (event: KeyboardEvent<HTMLDivElement>) => {
        if (tabs.length === 0) return;
        let next: number | undefined;
        if (event.key === "ArrowRight") {
            next = (currentIndex + 1) % tabs.length;
        } else if (event.key === "ArrowLeft") {
            next = (currentIndex - 1 + tabs.length) % tabs.length;
        } else if (event.key === "Home") {
            next = 0;
        } else if (event.key === "End") {
            next = tabs.length - 1;
        }
        if (next === undefined) return;
        event.preventDefault();
        selectTab(next);
        tabRefs.current[next]?.focus();
    };

    return (
        <div className={[classes.Panels, className].filter(Boolean).join(" ")}>
            <div
                role="tablist"
                className={classes.TabList}
                onKeyDown={onKeyDown}
            >
                {tabs.map((tab, index) => {
                    const tabId = `${baseId}-tab-${index}`;
                    const panelId = `${baseId}-panel-${index}`;
                    const selected = index === currentIndex;
                    return (
                        <button
                            key={tab.id ?? index}
                            ref={(el) => {
                                tabRefs.current[index] = el;
                            }}
                            type="button"
                            role="tab"
                            id={tabId}
                            aria-controls={panelId}
                            aria-selected={selected}
                            tabIndex={selected ? 0 : -1}
                            className={
                                selected
                                    ? [classes.Tab, classes.Active].join(" ")
                                    : classes.Tab
                            }
                            onClick={() => selectTab(index)}
                        >
                            {tab.label}
                        </button>
                    );
                })}
            </div>
            {tabs.map((tab, index) => {
                const tabId = `${baseId}-tab-${index}`;
                const panelId = `${baseId}-panel-${index}`;
                return (
                    <div
                        key={tab.id ?? index}
                        role="tabpanel"
                        id={panelId}
                        aria-labelledby={tabId}
                        hidden={index !== currentIndex}
                        className={classes.View}
                    >
                        {tab.content}
                    </div>
                );
            })}
        </div>
    );
};

export default Panels;

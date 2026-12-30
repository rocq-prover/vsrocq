import { FunctionComponent, useLayoutEffect, useRef } from "react";
import { Panels, type PanelTab } from "shared-ui";

import { Goal } from "../../types";
import GoalBlock from "../molecules/GoalBlock";

import classes from "./GoalTabs.module.css";

type GoalSectionProps = {
    goals: Goal[];
    maxDepth: number;
    helpMessageHandler: (message: string) => void;
};

const goalSection: FunctionComponent<GoalSectionProps> = (props) => {
    const { goals, maxDepth, helpMessageHandler } = props;
    const goalRefs = useRef<Array<HTMLDivElement | null>>([]);
    useLayoutEffect(() => {
        goalRefs.current = goalRefs.current.slice(0, goals.length);
        setTimeout(() => scrollToBottomOfGoal(0), 200);
    }, [goals]);

    const scrollToBottomOfGoal = (i: number) => {
        if (goalRefs.current) {
            if (goalRefs.current[i]) {
                goalRefs.current[i]!.scrollIntoView({
                    behavior: "smooth",
                    block: "end",
                    inline: "nearest",
                });
            }
        }
    };

    const tabs: PanelTab[] = goals.map((goal, index) => {
        const tabName =
            "Goal " + (index + 1) + (goal.name ? `: ${goal.name}` : "");
        return {
            id: "tab-" + index,
            label: tabName,
            onSelect: () => scrollToBottomOfGoal(index),
            content: (
                <>
                    <GoalBlock
                        goal={goal}
                        goalIndicator={index + 1 + " / " + goals.length}
                        maxDepth={maxDepth}
                        helpMessageHandler={helpMessageHandler}
                        displayHyps={true}
                    />
                    <div
                        ref={(el) => {
                            goalRefs.current[index] = el;
                        }}
                    />
                </>
            ),
        };
    });

    return <Panels tabs={tabs} className={classes.View} />;
};

export default goalSection;

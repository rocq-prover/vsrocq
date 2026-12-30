import { FunctionComponent } from "react";

import { VscGear } from "react-icons/vsc";
import { Badge, Button, Panels } from "shared-ui";

import {
    ProofViewGoals,
    ProofViewGoalsKey,
    ProofViewMessage,
} from "../../types";
import Accordion from "../atoms/Accordion";
import EmptyState from "../atoms/EmptyState";
import Message from "../atoms/Message";
import GoalSection from "../organisms/GoalSection";

import { VscPass, VscWarning } from "react-icons/vsc";
import classes from "./GoalPage.module.css";

type ProofViewPageProps = {
    goals: ProofViewGoals;
    messages: ProofViewMessage[];
    collapseGoalHandler: (id: string, key: ProofViewGoalsKey) => void;
    toggleContextHandler: (id: string, key: ProofViewGoalsKey) => void;
    displaySetting: string;
    maxDepth: number;
    settingsClickHandler: () => void;
    helpMessage: string;
    helpMessageHandler: (message: string) => void;
};

const proofViewPage: FunctionComponent<ProofViewPageProps> = (props) => {
    const {
        goals,
        messages,
        displaySetting,
        collapseGoalHandler,
        maxDepth,
        settingsClickHandler,
        helpMessage,
        helpMessageHandler,
        toggleContextHandler,
    } = props;

    const renderGoals = () => {
        const goalBadge = <Badge>{goals!.main.length}</Badge>;
        const shelvedBadge = <Badge>{goals!.shelved.length}</Badge>;
        const givenUpBadge = <Badge>{goals!.givenUp.length}</Badge>;

        const panels = [
            {
                id: "main",
                label: <>Main {goalBadge}</>,
                content: (
                    <GoalSection
                        key={"goals"}
                        goals={goals!.main}
                        unfocusedGoals={goals!.unfocused}
                        collapseGoalHandler={(id) =>
                            collapseGoalHandler(
                                id,
                                goals!.main.length
                                    ? ProofViewGoalsKey.main
                                    : ProofViewGoalsKey.unfocused,
                            )
                        }
                        toggleContextHandler={(id) =>
                            toggleContextHandler(
                                id,
                                goals!.main.length
                                    ? ProofViewGoalsKey.main
                                    : ProofViewGoalsKey.unfocused,
                            )
                        }
                        displaySetting={displaySetting}
                        emptyMessage={
                            goals!.shelved.length
                                ? "There are shelved goals. Try using `Unshelve.`"
                                : goals!.givenUp.length
                                  ? "There are some goals you gave up. Go back and solve them, or use `Admitted.`"
                                  : goals!.unfocused.length
                                    ? "The subproof is complete."
                                    : "There are no more subgoals"
                        }
                        emptyIcon={
                            goals!.shelved.length === 0 &&
                            goals!.givenUp.length === 0 ? (
                                <VscPass />
                            ) : (
                                <VscWarning />
                            )
                        }
                        maxDepth={maxDepth}
                        helpMessageHandler={helpMessageHandler}
                    />
                ),
            },
            {
                id: "shelved",
                label: <>Shelved {shelvedBadge}</>,
                content: (
                    <GoalSection
                        key="shelved"
                        goals={goals!.shelved}
                        collapseGoalHandler={(id) =>
                            collapseGoalHandler(id, ProofViewGoalsKey.shelved)
                        }
                        toggleContextHandler={(id) =>
                            toggleContextHandler(id, ProofViewGoalsKey.shelved)
                        }
                        displaySetting={displaySetting}
                        emptyMessage="There are no shelved goals"
                        maxDepth={maxDepth}
                        helpMessageHandler={helpMessageHandler}
                    />
                ),
            },
            {
                id: "givenup",
                label: <>Given up {givenUpBadge}</>,
                content: (
                    <GoalSection
                        key="givenup"
                        goals={goals!.givenUp}
                        collapseGoalHandler={(id) =>
                            collapseGoalHandler(id, ProofViewGoalsKey.givenUp)
                        }
                        toggleContextHandler={(id) =>
                            toggleContextHandler(id, ProofViewGoalsKey.givenUp)
                        }
                        displaySetting={displaySetting}
                        emptyMessage="There are no given up goals"
                        maxDepth={maxDepth}
                        helpMessageHandler={helpMessageHandler}
                    />
                ),
            },
        ];

        return <Panels tabs={panels} className={classes.View} />;
    };

    const displayMessages = messages.map((m) => {
        return <Message message={m[1]} severity={m[0]} maxDepth={maxDepth} />;
    });

    const collapsibleGoalsDisplay =
        goals === null ? (
            <EmptyState message="Not in proof mode" />
        ) : (
            renderGoals()
        );

    return (
        <div className={classes.Page}>
            <div className={classes.ButtonContainer}>
                <div className={classes.HelpMessage}>{helpMessage}</div>
                <Button
                    appearance="icon"
                    onClick={settingsClickHandler}
                    onMouseOver={() => {
                        helpMessageHandler("Open proof view panel settings.");
                    }}
                    onMouseOut={() => {
                        helpMessageHandler("");
                    }}
                    aria-label="Settings"
                >
                    <VscGear />
                </Button>
            </div>
            <Accordion title={"Proof"} collapsed={false}>
                {collapsibleGoalsDisplay}
            </Accordion>
            <Accordion title="Messages" collapsed={false}>
                <div className={classes.Panel}>{displayMessages}</div>
            </Accordion>
        </div>
    );
};

export default proofViewPage;

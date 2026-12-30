import React, { FunctionComponent, useEffect, useState } from "react";
import { VscChevronDown } from "react-icons/vsc";
import { Button } from "shared-ui";

import classes from "./Accordion.module.css";

type AccordionProps = {
    collapsed: boolean;
    title: string;
    collapseHandler?: (params: any) => void;
    seconaryActionHandler?: (params: any) => void;
    seconaryActionIcon?: React.ReactNode;
    children: React.ReactNode;
};

const accordion: FunctionComponent<AccordionProps> = (props) => {
    const {
        title,
        collapseHandler,
        seconaryActionHandler,
        seconaryActionIcon,
    } = props;
    const [collapsed, setCollapsed] = useState(props.collapsed);
    useEffect(() => {
        setCollapsed(props.collapsed);
    }, [props.collapsed]);

    const panelClasses = [classes.Panel];
    if (collapsed) {
        panelClasses.push(classes.Closed);
    }

    const toggleCollapse = collapseHandler
        ? collapseHandler
        : () => setCollapsed(!collapsed);

    const secondaryActionButton =
        seconaryActionHandler !== undefined &&
        seconaryActionIcon !== undefined ? (
            <Button
                appearance="icon"
                onClick={seconaryActionHandler}
                className={classes.Demphasize}
            >
                {seconaryActionIcon}
            </Button>
        ) : null;
    const secondaryAction = collapsed ? null : secondaryActionButton;
    const actionRow = (
        <div>
            {secondaryAction}
            <Button
                appearance="icon"
                aria-label="Collapse"
                onClick={toggleCollapse}
            >
                <VscChevronDown
                    className={
                        !collapsed
                            ? [classes.Rotated, classes.Demphasize].join(" ")
                            : ""
                    }
                />
            </Button>
        </div>
    );

    return (
        <div className={classes.Block}>
            {/* The header with title and button */}
            <div className={classes.Header}>
                <span className={!collapsed ? classes.Demphasize : ""}>
                    {title}
                </span>
                {actionRow}
            </div>

            {/* The panel that collapses */}
            <div className={panelClasses.join(" ")}>{props.children}</div>
        </div>
    );
};

export default accordion;

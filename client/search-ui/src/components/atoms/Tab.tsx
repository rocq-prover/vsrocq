import React, { FunctionComponent } from "react";

import { VscChromeClose } from "react-icons/vsc";
import { Button } from "shared-ui";
import classes from "./Tab.module.css";

type TabProps = {
    isSelected: boolean;
    noClose?: boolean;
    closeTabHandler: () => void;
    onClick: () => void;
    children: React.ReactNode;
};

const tab: FunctionComponent<TabProps> = (props) => {
    const { isSelected, onClick, closeTabHandler, noClose = false } = props;

    const classNames = isSelected
        ? [classes.Tab, classes.Active]
        : [classes.Tab, classes.Inactive];
    const buttonClassNames = noClose
        ? [classes.SmallButton, classes.Hidden]
        : [classes.SmallButton];

    return (
        <div className={classNames.join(" ")} onClick={onClick}>
            <div className={classes.Text}>{props.children}</div>

            <Button
                className={buttonClassNames.join(" ")}
                disabled={noClose}
                appearance="icon"
                aria-label="Delete"
                onClick={(event) => {
                    event.stopPropagation();
                    closeTabHandler();
                }}
            >
                <VscChromeClose />
            </Button>
        </div>
    );
};

export default tab;

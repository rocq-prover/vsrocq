import { ChangeEvent, FunctionComponent } from "react";
import { Dropdown as SharedDropdown } from "shared-ui";

type DropdownProps = {
    onChange: (e: ChangeEvent<HTMLSelectElement>) => void;
    selectedValue: string;
    options: string[];
    optionLabels?: string[];
    classes: string[];
};

const dropdown: FunctionComponent<DropdownProps> = (props) => {
    const { options, optionLabels, selectedValue, onChange, classes } = props;

    return (
        <SharedDropdown
            className={classes.join(" ")}
            selectedValue={selectedValue}
            options={options}
            optionLabels={optionLabels}
            onChange={onChange}
        />
    );
};

export default dropdown;

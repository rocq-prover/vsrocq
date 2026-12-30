import { ChangeEvent, SelectHTMLAttributes } from "react";

import classes from "./Dropdown.module.css";

type DropdownProps = Omit<
    SelectHTMLAttributes<HTMLSelectElement>,
    "onChange" | "value"
> & {
    options: string[];
    optionLabels?: string[];
    selectedValue: string;
    onChange: (e: ChangeEvent<HTMLSelectElement>) => void;
};

const Dropdown = ({
    options,
    optionLabels,
    selectedValue,
    onChange,
    className,
    ...rest
}: DropdownProps) => (
    <span className={[classes.Wrapper, className].filter(Boolean).join(" ")}>
        <select
            className={classes.Select}
            value={selectedValue}
            onChange={onChange}
            {...rest}
        >
            {options.map((option, index) => (
                <option key={option} value={option}>
                    {optionLabels ? optionLabels[index] : option}
                </option>
            ))}
        </select>
        <span className={classes.Chevron} aria-hidden="true" />
    </span>
);

export default Dropdown;
